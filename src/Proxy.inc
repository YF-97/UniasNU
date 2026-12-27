// SPDX-License-Identifier: BSD-2-Clause-Patent
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <net/route.h>
#include <netinet/in.h>
#include <poll.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <unistd.h>

// Only check the configured loopback listener. No payload, DNS or remote request.
static int localProxyState(int port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    int state = -1;
    if (fcntl(fd,F_SETFL,O_NONBLOCK) == 0) {
        struct sockaddr_in addr = {.sin_len=sizeof(addr),.sin_family=AF_INET,
            .sin_port=htons(port),.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
        if (!connect(fd,(struct sockaddr *)&addr,sizeof(addr))) state=1;
        else if (errno==ECONNREFUSED) state=0;
        else if (errno==EINPROGRESS) {
            struct pollfd p = {.fd=fd,.events=POLLOUT};
            int err=0;
            socklen_t len=sizeof(err);
            if (poll(&p,1,2)>0 && !getsockopt(fd,SOL_SOCKET,SO_ERROR,&err,&len)) state=err==0;
        }
    }
    close(fd);
    return state;
}

static inline size_t nuRouteRoundup(size_t a) {
    return a > 0 ? (1 + ((a - 1) | (sizeof(uint32_t) - 1))) : sizeof(uint32_t);
}

// Detect an active utun* interface carrying a default route (0.0.0.0/0) or
// split-tunnel proxy route (0.0.0.0/1 or 128.0.0.0/1). This avoids false
// positives from idle macOS system utun interfaces used by iCloud/Continuity.
__attribute__((unused)) static BOOL detectActiveTunInterface(char *outIf, size_t cap) {
    if (outIf && cap > 0) outIf[0] = '\0';
    int mib[6] = { CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_DUMP, 0 };
    size_t needed = 0;
    if (sysctl(mib, 6, NULL, &needed, NULL, 0) != 0 || needed == 0) return NO;
    size_t alloc = needed + 4096;
    uint8_t *buf = (uint8_t *)malloc(alloc);
    if (!buf) return NO;
    if (sysctl(mib, 6, buf, &alloc, NULL, 0) != 0) {
        free(buf);
        return NO;
    }

    int bestScore = 0;
    char bestIf[IFNAMSIZ] = {0};
    for (size_t off = 0; off + sizeof(struct rt_msghdr) <= alloc; ) {
        const struct rt_msghdr *rtm = (const struct rt_msghdr *)(buf + off);
        if (rtm->rtm_msglen < sizeof(struct rt_msghdr) || off + rtm->rtm_msglen > alloc) break;
        size_t nextOff = off + rtm->rtm_msglen;
        if ((rtm->rtm_flags & RTF_UP) && (rtm->rtm_addrs & RTA_DST) && rtm->rtm_index > 0) {
            const uint8_t *p = buf + off + sizeof(struct rt_msghdr);
            const uint8_t *end = buf + nextOff;
            const struct sockaddr *dst = NULL, *mask = NULL;
            for (int i = 0; i < RTAX_MAX && p + sizeof(uint8_t) <= end; ++i) {
                if (!(rtm->rtm_addrs & (1 << i))) continue;
                const struct sockaddr *sa = (const struct sockaddr *)p;
                size_t step = nuRouteRoundup(sa->sa_len);
                if (p + step > end) break;
                if (i == RTAX_DST) dst = sa;
                else if (i == RTAX_NETMASK) mask = sa;
                p += step;
            }
            if (dst && dst->sa_family == AF_INET && dst->sa_len >= 8) {
                uint32_t daddr = ((const struct sockaddr_in *)dst)->sin_addr.s_addr;
                // BSD/macOS PF_ROUTE compacts RTAX_NETMASK sockaddrs and often sets sa_family = 0.
                // e.g. 128.0/1 has sa_len = 5 (only first byte 0x80 of sin_addr is present).
                uint32_t maddr = 0xFFFFFFFFu;
                if (mask) {
                    if (mask->sa_len == 0) {
                        maddr = 0;
                    } else {
                        uint8_t mb[4] = {0, 0, 0, 0};
                        const size_t addrOff = offsetof(struct sockaddr_in, sin_addr);
                        if (mask->sa_len > addrOff) {
                            size_t copyLen = mask->sa_len - addrOff;
                            if (copyLen > 4) copyLen = 4;
                            memcpy(mb, ((const uint8_t *)mask) + addrOff, copyLen);
                        }
                        memcpy(&maddr, mb, 4);
                    }
                }

                // Split-tunnel proxy routes (0.0.0.0/1, 128.0.0.0/1, 64.0.0.0/2) beat generic default route.
                int score = 0;
                uint32_t dh = ntohl(daddr), mh = ntohl(maddr);
                if ((dh == 0x00000000u || dh == 0x80000000u) && mh == 0x80000000u) score = 3;
                else if (dh == 0x40000000u && mh == 0xC0000000u) score = 2;
                else if (dh == 0x00000000u && mh == 0x00000000u) score = 1;

                if (score > bestScore) {
                    char ifname[IFNAMSIZ] = {0};
                    if (if_indextoname(rtm->rtm_index, ifname) && strncmp(ifname, "utun", 4) == 0) {
                        bestScore = score;
                        snprintf(bestIf, sizeof(bestIf), "%s", ifname);
                    }
                }
            }
        }
        off = nextOff;
    }
    free(buf);
    if (bestScore > 0 && bestIf[0]) {
        if (outIf && cap > 0) snprintf(outIf, cap, "%s", bestIf);
        return YES;
    }
    return NO;
}

static BOOL proxyEnabled(NSDictionary *d) {
    return [d[@"HTTPEnable"] boolValue] || [d[@"HTTPSEnable"] boolValue] ||
           [d[@"SOCKSEnable"] boolValue] || [d[@"ProxyAutoConfigEnable"] boolValue] ||
           [d[@"ProxyAutoDiscoveryEnable"] boolValue];
}

// Only a matching wide route qualifies, never the mere presence of a utun device.
static BOOL proxyOrTunnelEnabled(NSDictionary *config, const char *routeIf) {
    return proxyEnabled(config) || (routeIf && routeIf[0]);
}

static NSString *proxySummaryWithTun(NSDictionary *d, const char *tunIf) {
    if (d) {
        for (NSString *kind in @[@"HTTPS",@"HTTP",@"SOCKS"]) {
            if (![d[[kind stringByAppendingString:@"Enable"]] boolValue]) continue;
            NSString *host = d[[kind stringByAppendingString:@"Proxy"]];
            int port = [d[[kind stringByAppendingString:@"Port"]] intValue];
            if (![host isKindOfClass:NSString.class] || !host.length || port<1 || port>65535 ||
                [host rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"@/?#"]].location!=NSNotFound)
                continue;
            int state = [host isEqual:@"127.0.0.1"] ? localProxyState(port) : -1;
            NSString *base = [NSString stringWithFormat:@"%@ · %@:%d",L(state<0 ? @"nu.enabled" : state ? @"nu.ok" : @"nu.down"),host,port];
            if (tunIf && tunIf[0]) return [NSString stringWithFormat:@"%@ · %s", base, tunIf];
            return base;
        }
        if ([d[@"ProxyAutoConfigEnable"] boolValue] || [d[@"ProxyAutoDiscoveryEnable"] boolValue])
            return tunIf && tunIf[0] ? [NSString stringWithFormat:@"%@ · %s", L(@"nu.auto"), tunIf] : L(@"nu.auto");
    }
    if (tunIf && tunIf[0])
        return [NSString stringWithFormat:L(@"nu.tun"), tunIf];
    if (!d) return @"--";
    return proxyEnabled(d) ? L(@"nu.enabled") : L(@"nu.off");
}

static inline NSString *proxySummary(NSDictionary *d) {
    return proxySummaryWithTun(d, NULL);
}
