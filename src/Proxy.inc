// SPDX-License-Identifier: BSD-2-Clause-Patent
#include <fcntl.h>
#include <poll.h>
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

static BOOL proxyEnabled(NSDictionary *d) {
    return [d[@"HTTPEnable"] boolValue] || [d[@"HTTPSEnable"] boolValue] ||
           [d[@"SOCKSEnable"] boolValue] || [d[@"ProxyAutoConfigEnable"] boolValue] ||
           [d[@"ProxyAutoDiscoveryEnable"] boolValue];
}

static NSString *proxySummary(NSDictionary *d) {
    if (!d) return @"--";
    for (NSString *kind in @[@"HTTPS",@"HTTP",@"SOCKS"]) {
        if (![d[[kind stringByAppendingString:@"Enable"]] boolValue]) continue;
        NSString *host = d[[kind stringByAppendingString:@"Proxy"]];
        int port = [d[[kind stringByAppendingString:@"Port"]] intValue];
        if (![host isKindOfClass:NSString.class] || !host.length || port<1 || port>65535 ||
            [host rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"@/?#"]].location!=NSNotFound)
            continue;
        int state = [host isEqual:@"127.0.0.1"] ? localProxyState(port) : -1;
        return [NSString stringWithFormat:@"%@ · %@:%d",L(state<0 ? @"nu.enabled" : state ? @"nu.ok" : @"nu.down"),host,port];
    }
    return [d[@"ProxyAutoConfigEnable"] boolValue] || [d[@"ProxyAutoDiscoveryEnable"] boolValue] ?
           L(@"nu.auto") : proxyEnabled(d) ? L(@"nu.enabled") : L(@"nu.off");
}
