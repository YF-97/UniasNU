// SPDX-License-Identifier: BSD-2-Clause-Patent
// System metrics collector for ErhaiStatus.
// The menu bar reads Mach host counters, 64-bit NET_RT_IFLIST2 byte counters and AppleSmartBattery; the panel's
// details are read only while it shows them.
#import "SystemMetrics.h"
#import "NUTrace.h"
#import "StatusFormat.h"
#include <CoreGraphics/CoreGraphics.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/pwr_mgt/IOPM.h>
#include <SystemConfiguration/SystemConfiguration.h>
#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <netinet/in.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <time.h>

#include "Sheng.h"
#include "ShengDetails.inc"
#include "Proxy.inc"

enum { kErhaiMaxTrackedIfs = 24 };

typedef struct {
    uint16_t index;
    char name[16];
    uint64_t ibytes;
    uint64_t obytes;
} ErhaiIfCounter;

typedef struct {
    uint16_t index;
    char name[16];
    ErhaiNetLinkKind kind;
} ErhaiIfKind;

static BOOL readSysctlU64(const char *name, uint64_t *out) {
    size_t sz = sizeof(*out);
    return sysctlbyname(name, out, &sz, NULL, 0) == 0 && sz == sizeof(*out);
}

static BOOL readSysctlInt(const char *name, int *out) {
    size_t sz = sizeof(*out);
    return sysctlbyname(name, out, &sz, NULL, 0) == 0 && sz == sizeof(*out);
}

static NSString *readSysctlString(const char *name) {
    char buf[64] = "";
    size_t sz = sizeof(buf) - 1;
    if (sysctlbyname(name, buf, &sz, NULL, 0) != 0 || buf[0] == '\0') return nil;
    return [NSString stringWithUTF8String:buf];
}

static NSString *readMachineName(void) {
    io_registry_entry_t product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product");
    NSString *name = ErhaiRegString(ErhaiRegProperty(product, @"product-name"));
    if (product) IOObjectRelease(product);
    return name ?: readSysctlString("hw.model") ?: @"Mac";
}

static NSString *readAcceleratorModel(void) {
    io_service_t accel = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"));
    NSString *model = ErhaiRegString(ErhaiRegProperty(accel, @"model"));
    if (accel) IOObjectRelease(accel);
    return model;
}

static BOOL regInt(io_service_t svc, NSString *key, int64_t *out) {
    return ErhaiRegInt(ErhaiRegProperty(svc, key), out);
}

static BOOL regBool(io_service_t svc, NSString *key, BOOL *out) {
    int64_t v = 0;
    if (!regInt(svc, key, &v)) return NO;
    *out = v != 0;
    return YES;
}

// A maximum or limit of 0 or less means none is set.
static BOOL readLimit(ErhaiSource *source, double *value, NSUInteger index) {
    return [source read:value at:index] && *value > 0.0;
}

@implementation ErhaiMetricsCollector {
    ErhaiProfile *_profile;
    host_t _host;
    vm_size_t _pageSize;
    uint64_t _totalMemBytes;

    BOOL _havePrevCpu;
    NUTicks _coreTicks[8];
    natural_t _lastCount;
    uint64_t _prevUser;
    uint64_t _prevNice;
    uint64_t _prevSys;
    uint64_t _prevIdle;
    ErhaiCpuSample _lastCpuSample;

    uint8_t *_netBuf;
    size_t _netBufCap;
    BOOL _haveNetSample;
    uint64_t _prevNetNs;
    uint64_t _cumulativeRx;
    uint64_t _cumulativeTx;
    unsigned _prevIfCount;
    ErhaiIfCounter _prevIfs[kErhaiMaxTrackedIfs];
    ErhaiNetSample _lastNetSample;
    unsigned _ifKindCount;
    ErhaiIfKind _ifKinds[kErhaiMaxTrackedIfs];

    unsigned _perfLevelCount;
    unsigned _perfLevelCores[kErhaiMaxClusters];
    time_t _bootTime;
    BOOL _displayRead;
    BOOL _displayValid;
    uint32_t _displayWidthPx;
    uint32_t _displayHeightPx;
    double _displayRefreshHz;
    int64_t _designCapacity;

    ErhaiSource *_clusterFreq;
    ErhaiSource *_clusterMaxFreq;
    ErhaiSource *_clusterLimitFreq;
    ErhaiSource *_cpuTemp;
    ErhaiSource *_speedLimit;
    ErhaiSource *_gpuMaxFreq;
    ErhaiSource *_gpuLimitFreq;
    ErhaiSource *_gpuIrq;
    ErhaiSource *_gpuTemp;
    ErhaiSource *_skinTemp;
    ErhaiSource *_refreshRate;
    ErhaiSource *_brightness;

    BOOL _sheng;
    NuGauge _gauge;
    NuFps _fps;
    NSDictionary *_proxyConfig;
    char _proxyTun[16];
    NSString *_proxyText;
    double _proxyRead;
    double _emaChargeMin;
    double _emaDischargeMin;
    BOOL _lastPowerOnline;
    BOOL _lastPowerCharging;
    ErhaiService *_battery;
}

- (instancetype)initWithProfile:(ErhaiProfile *)profile {
    self = [super init];
    if (!self) return nil;
    _profile = profile;
    _host = mach_host_self();
    _pageSize = 4096;
    (void)host_page_size(_host, &_pageSize);
    (void)readSysctlU64("hw.memsize", &_totalMemBytes);

    NSMutableArray *names = [NSMutableArray array];
    int levels = 0;
    if (readSysctlInt("hw.nperflevels", &levels) && levels > 0) {
        if (levels > kErhaiMaxClusters) levels = kErhaiMaxClusters;
        for (int i = 0; i < levels; ++i) {
            char key[64];
            snprintf(key, sizeof(key), "hw.perflevel%d.physicalcpu", i);
            int cores = 0;
            if (!readSysctlInt(key, &cores) || cores <= 0) break;
            snprintf(key, sizeof(key), "hw.perflevel%d.name", i);
            [names addObject:readSysctlString(key) ?: @""];
            _perfLevelCores[_perfLevelCount++] = (unsigned)cores;
        }
    }
    _clusterNames = profile.clusterNames.count > 0 ? profile.clusterNames : [names copy];
    _battery = [[ErhaiService alloc] initWithClass:@"ShengBattery"];
    _sheng = _battery.service != 0;
    _machineName = _sheng ? @"Xiaomi Pad 6S Pro" : readMachineName();
    _gpuName = [[profile source:kErhaiSlotGpuName] string] ?: readAcceleratorModel();

    _clusterFreq = [profile source:kErhaiSlotClusterFreq];
    _clusterMaxFreq = [profile source:kErhaiSlotClusterMaxFreq];
    _clusterLimitFreq = [profile source:kErhaiSlotClusterLimitFreq];
    _cpuTemp = [profile source:kErhaiSlotCpuTemp];
    _speedLimit = [profile source:kErhaiSlotCpuSpeedLimit];
    _gpuMaxFreq = [profile source:kErhaiSlotGpuMaxFreq];
    _gpuLimitFreq = [profile source:kErhaiSlotGpuLimitFreq];
    _gpuIrq = [profile source:kErhaiSlotGpuIrq];
    _gpuTemp = [profile source:kErhaiSlotGpuTemp];
    _skinTemp = [profile source:kErhaiSlotSkinTemp];
    _refreshRate = [profile source:kErhaiSlotRefreshRate];
    _brightness = [profile source:kErhaiSlotBrightness];
    if (!_sheng) _battery = [[ErhaiService alloc] initWithClass:@"AppleSmartBattery"];
    _kernelRelease = readSysctlString("kern.osrelease");
    if (_sheng) {
        char version[512]={0};
        if (nuRead("kern.version",version,sizeof version) && strstr(version,"DEVELOPMENT"))
            _kernelRelease = [_kernelRelease stringByAppendingString:@" · DEVELOPMENT"];
    }
    struct timeval bt = {0};
    size_t btSize = sizeof(bt);
    if (sysctlbyname("kern.boottime", &bt, &btSize, NULL, 0) == 0) _bootTime = bt.tv_sec;
    return self;
}

- (void)dealloc {
    if (_host) mach_port_deallocate(mach_task_self(), _host);
    free(_netBuf);
}

// The profile's controller classes first, then the System Configuration type; an Ethernet below a USB host is USB.
- (ErhaiNetLinkKind)classifyInterface:(const char *)name {
    io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, IOBSDNameMatching(kIOMainPortDefault, 0, name));
    __block ErhaiNetLinkKind kind = ErhaiNetLinkNone;
    if (svc) {
        [_profile.networkClasses enumerateKeysAndObjectsUsingBlock:^(NSString *cls, NSNumber *k, BOOL *stop) {
            if (ErhaiRegConformsUpward(svc, cls.UTF8String)) {
                kind = (ErhaiNetLinkKind)k.integerValue;
                *stop = YES;
            }
        }];
    }
    if (kind == ErhaiNetLinkNone) {
        NSString *bsd = [NSString stringWithUTF8String:name];
        NSArray *all = CFBridgingRelease(SCNetworkInterfaceCopyAll());
        for (id obj in all) {
            SCNetworkInterfaceRef iface = (__bridge SCNetworkInterfaceRef)obj;
            if (![bsd isEqualToString:(__bridge NSString *)SCNetworkInterfaceGetBSDName(iface)]) continue;
            CFStringRef type = SCNetworkInterfaceGetInterfaceType(iface);
            if (CFEqual(type, kSCNetworkInterfaceTypeIEEE80211)) kind = ErhaiNetLinkWiFi;
            else if (CFEqual(type, kSCNetworkInterfaceTypeWWAN)) kind = ErhaiNetLinkCellular;
            break;
        }
    }
    if (kind == ErhaiNetLinkNone) {
        kind = svc && ErhaiRegConformsUpward(svc, "IOUSBHostDevice") ? ErhaiNetLinkUSB : ErhaiNetLinkEthernet;
    }
    if (svc) IOObjectRelease(svc);
    return kind;
}

- (ErhaiNetLinkKind)kindOfInterface:(const char *)name index:(uint16_t)index {
    for (unsigned i = 0; i < _ifKindCount; ++i) {
        if (_ifKinds[i].index == index && strcmp(_ifKinds[i].name, name) == 0) return _ifKinds[i].kind;
    }
    ErhaiNetLinkKind kind = [self classifyInterface:name];
    ErhaiIfKind *slot = &_ifKinds[_ifKindCount < kErhaiMaxTrackedIfs ? _ifKindCount++ : kErhaiMaxTrackedIfs - 1];
    slot->index = index;
    snprintf(slot->name, sizeof(slot->name), "%s", name);
    slot->kind = kind;
    return kind;
}

- (BOOL)isSheng { return _sheng; }

- (ErhaiCpuSample)sampleCpu {
    ErhaiCpuSample out = {0};
    natural_t cpuCount = 0;
    processor_info_array_t cpuInfo = NULL;
    mach_msg_type_number_t numCpuInfo = 0;
    kern_return_t kr = host_processor_info(_host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &cpuInfo, &numCpuInfo);
    if (kr != KERN_SUCCESS || !cpuInfo || cpuCount == 0 || numCpuInfo / CPU_STATE_MAX != cpuCount) {
        if (cpuInfo) vm_deallocate(mach_task_self(), (vm_address_t)cpuInfo, numCpuInfo * sizeof(integer_t));
        _havePrevCpu = NO;
        return out;
    }
    if (_lastCount != cpuCount) _havePrevCpu = NO;
    _lastCount = cpuCount;
    out.logicalCount = cpuCount;

    uint64_t user = 0, nice = 0, sys = 0, idle = 0;
    for (natural_t i = 0; i < cpuCount; ++i) {
        const integer_t *ticks = &cpuInfo[(size_t)i * CPU_STATE_MAX];
        if (cpuCount == 8) {
            NUTicks t = {(uint32_t)ticks[CPU_STATE_USER],(uint32_t)ticks[CPU_STATE_SYSTEM],
                         (uint32_t)ticks[CPU_STATE_NICE],(uint32_t)ticks[CPU_STATE_IDLE]};
            out.corePercent[i] = _havePrevCpu ? nuBusyPercent(_coreTicks[i],t) : NAN;
            _coreTicks[i] = t;
        }
        user += (uint32_t)ticks[CPU_STATE_USER];
        nice += (uint32_t)ticks[CPU_STATE_NICE];
        sys  += (uint32_t)ticks[CPU_STATE_SYSTEM];
        idle += (uint32_t)ticks[CPU_STATE_IDLE];
    }
    vm_deallocate(mach_task_self(), (vm_address_t)cpuInfo, (vm_size_t)numCpuInfo * sizeof(integer_t));

    if (_havePrevCpu) {
        uint64_t dUser = (uint64_t)(uint32_t)(user - _prevUser) + (uint32_t)(nice - _prevNice);
        uint64_t dSys  = (uint32_t)(sys - _prevSys);
        uint64_t dIdle = (uint32_t)(idle - _prevIdle);
        uint64_t dTot  = dUser + dSys + dIdle;
        if (dTot == 0) {
            return _lastCpuSample;
        }
        out.userPercent   = 100.0 * (double)dUser / (double)dTot;
        out.systemPercent = 100.0 * (double)dSys / (double)dTot;
        out.totalPercent  = 100.0 * (double)(dUser + dSys) / (double)dTot;
        out.valid = YES;
        _lastCpuSample = out;
    }
    _prevUser = user;
    _prevNice = nice;
    _prevSys  = sys;
    _prevIdle = idle;
    _havePrevCpu = YES;
    return out;
}

- (ErhaiMemSample)sampleMemory {
    ErhaiMemSample out = {0};
    out.totalBytes = _totalMemBytes;
    vm_statistics64_data_t vm = {0};
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    kern_return_t kr = host_statistics64(_host, HOST_VM_INFO64, (host_info64_t)&vm, &count);
    if (kr != KERN_SUCCESS) return out;

    uint64_t appPages = vm.internal_page_count > vm.purgeable_count
        ? (vm.internal_page_count - vm.purgeable_count) : 0;
    uint64_t wiredPages = vm.wire_count;
    uint64_t compPages = vm.compressor_page_count;

    out.appBytes = appPages * (uint64_t)_pageSize;
    out.wiredBytes = wiredPages * (uint64_t)_pageSize;
    out.compressedBytes = compPages * (uint64_t)_pageSize;
    out.usedBytes = (appPages + wiredPages + compPages) * (uint64_t)_pageSize;
    if (out.totalBytes > 0) {
        double pct = 100.0 * (double)out.usedBytes / (double)out.totalBytes;
        out.usedPercent = erhai_clamp_percent(pct);
    }
    out.valid = YES;
    return out;
}

- (ErhaiNetSample)sampleNetwork {
    uint64_t nowNs = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (_haveNetSample && nowNs >= _prevNetNs && (nowNs - _prevNetNs) < 50000000ULL) {
        return _lastNetSample;
    }

    ErhaiNetSample out = {0};

    int mib[6] = { CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0 };
    size_t len = 0;
    BOOL sysctlOk = NO;
    for (unsigned attempt = 0; attempt < 3; ++attempt) {
        size_t needed = 0;
        if (sysctl(mib, 6, NULL, &needed, NULL, 0) != 0 || needed == 0) {
            return _haveNetSample ? _lastNetSample : out;
        }
        size_t targetCap = needed + (needed >> 2) + 2048;
        if (attempt > 0 && _netBufCap * 2 > targetCap) {
            targetCap = _netBufCap * 2;
        }
        if (targetCap > _netBufCap) {
            uint8_t *nb = (uint8_t *)realloc(_netBuf, targetCap);
            if (!nb) return _haveNetSample ? _lastNetSample : out;
            _netBuf = nb;
            _netBufCap = targetCap;
        }
        len = _netBufCap;
        if (sysctl(mib, 6, _netBuf, &len, NULL, 0) == 0 && len > 0) {
            sysctlOk = YES;
            break;
        }
        if (errno != ENOMEM) {
            return _haveNetSample ? _lastNetSample : out;
        }
    }
    if (!sysctlOk) {
        return _haveNetSample ? _lastNetSample : out;
    }

    ErhaiIfCounter curIfs[kErhaiMaxTrackedIfs];
    unsigned curIfCount = 0;
    uint64_t tickDeltaRx = 0;
    uint64_t tickDeltaTx = 0;
    uint64_t totalRxPkts = 0;
    uint64_t totalTxPkts = 0;
    uint64_t totalErrs = 0;

    int bestRank = 0;
    uint64_t bestTraffic = 0;
    ErhaiNetLinkKind bestKind = ErhaiNetLinkNone;
    char bestName[16] = {0};

    size_t off = 0;
    const size_t minDlOffset = sizeof(struct if_msghdr2) + offsetof(struct sockaddr_dl, sdl_data);
    ErhaiRtMsgView view;
    while (erhai_rtmsg_next(_netBuf, len, &off, &view)) {
        if (view.type == RTM_IFINFO2 && view.msglen >= minDlOffset) {
            struct if_msghdr2 ifm2;
            memcpy(&ifm2, view.payload, sizeof(ifm2));
            const int reqFlags = IFF_UP | IFF_RUNNING;
            if ((ifm2.ifm_flags & reqFlags) == reqFlags && !(ifm2.ifm_flags & IFF_LOOPBACK)) {
                char ifname[16];
                if (erhai_extract_rt_ifname(view.payload, view.msglen,
                                            sizeof(struct if_msghdr2),
                                            offsetof(struct sockaddr_dl, sdl_family),
                                            offsetof(struct sockaddr_dl, sdl_nlen),
                                            offsetof(struct sockaddr_dl, sdl_data),
                                            AF_LINK, ifname, sizeof(ifname)) &&
                    erhai_is_counted_net_interface(ifname)) {
                    uint64_t ib = ifm2.ifm_data.ifi_ibytes;
                    uint64_t ob = ifm2.ifm_data.ifi_obytes;
                    totalRxPkts += ifm2.ifm_data.ifi_ipackets;
                    totalTxPkts += ifm2.ifm_data.ifi_opackets;
                    totalErrs += ifm2.ifm_data.ifi_ierrors + ifm2.ifm_data.ifi_oerrors;
                    uint64_t ifDelta = 0;

                    if (_haveNetSample) {
                        for (unsigned p = 0; p < _prevIfCount; ++p) {
                            if (_prevIfs[p].index == ifm2.ifm_index &&
                                strcmp(_prevIfs[p].name, ifname) == 0) {
                                uint64_t dRx = ib >= _prevIfs[p].ibytes ? (ib - _prevIfs[p].ibytes) : 0;
                                uint64_t dTx = ob >= _prevIfs[p].obytes ? (ob - _prevIfs[p].obytes) : 0;
                                tickDeltaRx += dRx;
                                tickDeltaTx += dTx;
                                ifDelta = dRx + dTx;
                                break;
                            }
                        }
                    }

                    if (curIfCount < kErhaiMaxTrackedIfs) {
                        ErhaiIfCounter *slot = &curIfs[curIfCount++];
                        slot->index = ifm2.ifm_index;
                        memcpy(slot->name, ifname, sizeof(slot->name));
                        slot->ibytes = ib;
                        slot->obytes = ob;
                    }

                    ErhaiNetLinkKind kind = [self kindOfInterface:ifname index:ifm2.ifm_index];
                    // Prefer an interface carrying live packets or real received frames over an empty stub en0.
                    int rank = (ifDelta > 0) ? 4 : ((ib > 0) ? (kind == ErhaiNetLinkWiFi ? 3 : 2) : 1);
                    if (rank > bestRank || (rank == bestRank && ifDelta > bestTraffic)) {
                        bestRank = rank;
                        bestTraffic = ifDelta;
                        bestKind = kind;
                        memcpy(bestName, ifname, sizeof(bestName));
                    }
                }
            }
        }
    }

    uint64_t prevCumRx = _cumulativeRx;
    uint64_t prevCumTx = _cumulativeTx;
    _cumulativeRx += tickDeltaRx;
    _cumulativeTx += tickDeltaTx;

    double dtSec = (_haveNetSample && nowNs > _prevNetNs) ? (double)(nowNs - _prevNetNs) / 1e9 : 0.0;
    out.valid = YES;
    out.activeLink = curIfCount > 0;
    out.primaryKind = out.activeLink ? bestKind : ErhaiNetLinkNone;
    memcpy(out.primaryInterface, bestName, sizeof(out.primaryInterface));
    if (_haveNetSample && dtSec <= 15.0) {
        out.rxBytesPerSec = erhai_compute_net_rate(prevCumRx, _cumulativeRx, dtSec);
        out.txBytesPerSec = erhai_compute_net_rate(prevCumTx, _cumulativeTx, dtSec);
    } else {
        out.rxBytesPerSec = 0;
        out.txBytesPerSec = 0;
    }
    out.sessionRxBytes = _cumulativeRx;
    out.sessionTxBytes = _cumulativeTx;
    out.totalRxPackets = totalRxPkts;
    out.totalTxPackets = totalTxPkts;
    out.totalErrors = totalErrs;

    _prevIfCount = curIfCount;
    if (curIfCount > 0) {
        memcpy(_prevIfs, curIfs, (size_t)curIfCount * sizeof(ErhaiIfCounter));
    }
    _prevNetNs = nowNs;
    _haveNetSample = YES;
    NSDictionary *config = CFBridgingRelease(SCDynamicStoreCopyProxies(NULL));
    char tunIf[16] = {0};
    detectActiveTunInterface(tunIf, sizeof(tunIf));
    if (![_proxyConfig isEqual:config] || strcmp(_proxyTun, tunIf) != 0) {
        _proxyConfig = config;
        snprintf(_proxyTun, sizeof(_proxyTun), "%s", tunIf);
        _proxyText = nil;
    }
    snprintf(out.proxyTun, sizeof(out.proxyTun), "%s", tunIf);
    out.proxyEnabled = proxyOrTunnelEnabled(config,tunIf);
    _lastNetSample = out;
    return out;
}

- (void)sampleAddressInto:(ErhaiPanelDetails *)out primaryInterface:(const char *)primaryIf {
    struct ifaddrs *ifap = NULL;
    if (getifaddrs(&ifap) != 0 || !ifap) return;
    int bestRank = 0;
    for (struct ifaddrs *ifa = ifap; ifa != NULL; ifa = ifa->ifa_next) {
        if (!ifa->ifa_name || !ifa->ifa_addr || ifa->ifa_addr->sa_family != AF_INET) continue;
        if ((ifa->ifa_flags & (IFF_UP | IFF_RUNNING)) != (IFF_UP | IFF_RUNNING) || (ifa->ifa_flags & IFF_LOOPBACK)) continue;
        if (!erhai_is_counted_net_interface(ifa->ifa_name)) continue;
        char ip[INET_ADDRSTRLEN] = {0};
        if (!inet_ntop(AF_INET, &((const struct sockaddr_in *)ifa->ifa_addr)->sin_addr, ip, sizeof(ip))) continue;
        BOOL routable = strncmp(ip, "169.254.", 8) != 0;
        BOOL primary = primaryIf && strcmp(ifa->ifa_name, primaryIf) == 0;
        int rank = (primary ? 2 : 0) + (routable ? 1 : 0) + 1;
        if (rank <= bestRank) continue;
        bestRank = rank;
        snprintf(out->addressInterface, sizeof(out->addressInterface), "%s", ifa->ifa_name);
        snprintf(out->address, sizeof(out->address), "%s", ip);
    }
    freeifaddrs(ifap);
}

- (void)sampleClustersInto:(ErhaiPanelDetails *)out {
    if (!(out->available & ErhaiAvailableClusterFreq)) {
        out->clusterCount = _perfLevelCount;
        for (unsigned i = 0; i < _perfLevelCount; ++i) out->clusters[i].cores = _perfLevelCores[i];
        return;
    }
    NSUInteger n = MIN([_clusterFreq count], (NSUInteger)kErhaiMaxClusters);
    double order[kErhaiMaxClusters];
    for (NSUInteger d = 0; d < n; ++d) {
        ErhaiClusterInfo *c = &out->clusters[d];
        double max = 0;
        c->freqValid = [_clusterFreq read:&c->mhz at:d];
        BOOL hasMax = readLimit(_clusterMaxFreq, &max, d);
        if (!readLimit(_clusterLimitFreq, &c->limitMhz, d)) c->limitMhz = hasMax ? max : 0.0;
        order[d] = hasMax ? max : c->mhz;
    }
    // Fastest first, the order of hw.perflevelN and of the profile's names.
    for (NSUInteger i = 0; i < n; ++i) {
        for (NSUInteger j = i + 1; j < n; ++j) {
            if (order[j] > order[i]) {
                double o = order[i]; order[i] = order[j]; order[j] = o;
                ErhaiClusterInfo t = out->clusters[i]; out->clusters[i] = out->clusters[j]; out->clusters[j] = t;
            }
        }
    }
    out->clusterCount = (unsigned)n;
    for (unsigned i = 0; i < n; ++i) out->clusters[i].cores = _perfLevelCount == n ? _perfLevelCores[i] : 0;
}

- (void)displayChanged {
    _displayRead = NO;
}

- (void)resetFps {
    nuFpsReset(&_fps);
}

- (void)readDisplay {
    _displayRead = YES;
    _displayValid = NO;
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(CGMainDisplayID());
    if (!mode) return;
    _displayWidthPx = (uint32_t)CGDisplayModeGetPixelWidth(mode);
    _displayHeightPx = (uint32_t)CGDisplayModeGetPixelHeight(mode);
    _displayRefreshHz = CGDisplayModeGetRefreshRate(mode);
    _displayValid = _displayWidthPx > 0 && _displayHeightPx > 0;
    CGDisplayModeRelease(mode);
}

- (ErhaiPanelDetails)sampleDetails:(ErhaiDetail)what primaryInterface:(const char *)primaryIf {
    ErhaiPanelDetails out = {0};
    if ([_clusterFreq count]) out.available |= ErhaiAvailableClusterFreq;
    if ([_cpuTemp count]) out.available |= ErhaiAvailableCpuTemp;
    if ([_speedLimit count]) out.available |= ErhaiAvailableSpeedLimit;
    if ([_gpuMaxFreq count]) out.available |= ErhaiAvailableGpuFreq;

    if (_sheng) out.available |= ErhaiAvailableClusterFreq | ErhaiAvailableCpuTemp;
    if (!_sheng && (what & ErhaiDetailClusters)) [self sampleClustersInto:&out];
    if (what & ErhaiDetailCpuTemp) out.cpuTempValid = [_cpuTemp read:&out.cpuTempC];
    if (what & ErhaiDetailSpeedLimit) out.speedLimitValid = readLimit(_speedLimit, &out.speedLimitPct, 0);

    if (what & ErhaiDetailLoad) {
        out.loadValid = getloadavg(out.load, 3) >= 3;
    }

    if (what & ErhaiDetailMemory) {
        struct xsw_usage xsw = {0};
        size_t xswSize = sizeof(xsw);
        if (sysctlbyname("vm.swapusage", &xsw, &xswSize, NULL, 0) == 0 && xswSize >= sizeof(xsw)) {
            out.swapValid = YES;
            out.swapUsedBytes = xsw.xsu_used;
        }
        int pressure = 0;
        if (readSysctlInt("kern.memorystatus_vm_pressure_level", &pressure)) {
            out.pressureValid = YES;
            out.pressureLevel = pressure;
        }
    }

    if (what & ErhaiDetailAddresses) {
        [self sampleAddressInto:&out primaryInterface:primaryIf];
        double now = NSProcessInfo.processInfo.systemUptime;
        if (!_proxyText || now-_proxyRead >= 5) {
            _proxyRead = now;
            _proxyText = proxySummaryWithTun(_proxyConfig, _proxyTun);
        }
        [_proxyText getCString:out.proxy maxLength:sizeof(out.proxy) encoding:NSUTF8StringEncoding];
    }

    if (what & ErhaiDetailHardware) {
        out.gpuFreqValid = readLimit(_gpuMaxFreq, &out.gpuMaxMhz, 0);
        if (!readLimit(_gpuLimitFreq, &out.gpuLimitMhz, 0)) out.gpuLimitMhz = 0.0;
        double irq = 0;
        out.gpuIrqActive = [_gpuIrq read:&irq] && irq != 0;
        out.gpuTempValid = [_gpuTemp read:&out.gpuTempC];
        out.skinTempValid = [_skinTemp read:&out.skinTempC];
    }
    if (what & (ErhaiDetailHardware | ErhaiDetailScreen)) {
        if (!_displayRead) [self readDisplay];
        out.displayValid = _displayValid;
        out.displayWidthPx = _displayWidthPx;
        out.displayHeightPx = _displayHeightPx;
        out.displayRefreshHz = _displayRefreshHz;
        double hz = 0;
        if ([_refreshRate read:&hz] && hz > 0) out.displayRefreshHz = hz;
    }
    if (what & ErhaiDetailHardware) {
        out.brightnessValid = [_brightness read:&out.brightnessPct];

        struct statfs fs;
        if (statfs("/System/Volumes/Data", &fs) == 0 || statfs("/", &fs) == 0) {
            uint64_t total = (uint64_t)fs.f_blocks * fs.f_bsize;
            uint64_t avail = (uint64_t)fs.f_bavail * fs.f_bsize;
            out.storageValid = total > 0;
            out.storageTotalBytes = total;
            out.storageUsedBytes = total > avail ? total - avail : 0;
        }
        time_t now = time(NULL);
        if (_bootTime > 0 && now > _bootTime) out.uptimeSeconds = (uint64_t)(now - _bootTime);
    }
    if (_sheng) nuDetails(&out, what, &_fps);
    return out;
}

- (ErhaiPowerSample)readPowerFull:(BOOL)full {
    ErhaiPowerSample out = {0};
    io_service_t batt = _battery.service;
    if (!batt) return out;

    BOOL rawExt = NO, ext = NO;
    BOOL hasRawExt = regBool(batt, @"AppleRawExternalConnected", &rawExt);
    BOOL hasExt = regBool(batt, @kIOPMPSExternalConnectedKey, &ext);
    out.online = hasRawExt ? rawExt : ext;
    regBool(batt, @kIOPMPSIsChargingKey, &out.charging);
    regBool(batt, @"FullyCharged", &out.fullyCharged);
    BOOL installed = YES;
    out.batteryInstalled = regBool(batt, @kIOPMPSBatteryInstalledKey, &installed) ? installed : YES;

    NSDictionary *tel = ErhaiRegProperty(batt, @"PowerTelemetryData");
    int64_t vin = 0, iin = 0, pin = 0, pbatt = 0, load = 0;
    BOOL telemetry = NO, hasBatt = NO, hasPin = NO;
    if ([tel isKindOfClass:[NSDictionary class]]) {
        if (ErhaiRegInt(tel[@"SystemVoltageIn"], &vin) && vin > 0) out.inputMv = (uint32_t)vin;
        if (ErhaiRegInt(tel[@"SystemCurrentIn"], &iin) && iin > 0) out.inputMa = (uint32_t)iin;
        hasPin = ErhaiRegInt(tel[@"SystemPowerIn"], &pin);
        hasBatt = ErhaiRegInt(tel[@"BatteryPower"], &pbatt);
        BOOL hasLoad = ErhaiRegInt(tel[@"SystemLoad"], &load);
        telemetry = hasPin || hasBatt || hasLoad;
    }
    out.valid = hasRawExt || hasExt || telemetry;

    int64_t adapterWatts = 0;
    int64_t cur = 0, max = 100;
    if (out.batteryInstalled && regInt(batt, @kIOPMPSCurrentCapacityKey, &cur)) {
        out.percent = (int)(regInt(batt, @kIOPMPSMaxCapacityKey, &max) && max > 0 && max != 100
                            ? (cur * 100 + max / 2) / max : cur);
        out.percent = MAX(0, MIN(100, out.percent));
        out.percentValid = YES;
        out.valid = YES;
    }
    BOOL hasCurrent = NO;
    if (full) {
        int64_t volt = 0, amp = 0, temp = 0, ttf = 0, tte = 0, fullCap = 0, cycles = 0;
        if (regInt(batt, @kIOPMPSVoltageKey, &volt) && volt > 0) out.voltageMv = (int)volt;
        hasCurrent = regInt(batt, @"InstantAmperage", &amp) || regInt(batt, @kIOPMPSAmperageKey, &amp);
        if (hasCurrent) out.amperageMa = (int)amp;
        if (regInt(batt, @"Temperature", &temp)) {
            out.temperatureC = (double)temp / 100.0;
            out.temperatureValid = out.temperatureC > -40.0 && out.temperatureC < 120.0;
        }
        // 65535 is the gauge's "not known".
        if (regInt(batt, @"AvgTimeToFull", &ttf) && ttf > 0 && ttf < 65535) out.timeToFullMin = (unsigned)ttf;
        if (regInt(batt, @"AvgTimeToEmpty", &tte) && tte > 0 && tte < 65535) out.timeToEmptyMin = (unsigned)tte;
        // ShengBattery publishes TimeRemaining in minutes; the direction follows IsCharging.
        int64_t mins = 0;
        if (_sheng && regInt(batt, @kIOPMPSTimeRemainingKey, &mins) && mins>0 && mins<65535) {
            if (out.online && out.charging && !out.timeToFullMin) out.timeToFullMin = (unsigned)mins;
            if (!out.online && !out.timeToEmptyMin) out.timeToEmptyMin = (unsigned)mins;
        }
        // Health: the full charge capacity over the design capacity, in mAh. Apple silicon publishes MaxCapacity as
        // a percentage, so the mAh is NominalChargeCapacity or AppleRawMaxCapacity there.
        if (out.batteryInstalled && !_designCapacity) regInt(batt, @kIOPMPSDesignCapacityKey, &_designCapacity);
        if (_designCapacity > 0 &&
            (regInt(batt, @"NominalChargeCapacity", &fullCap) || regInt(batt, @"AppleRawMaxCapacity", &fullCap) ||
             (regInt(batt, @kIOPMPSMaxCapacityKey, &fullCap) && fullCap > 100)) && fullCap > 0) {
            out.fullMah = (int)fullCap;
            out.designMah = (int)_designCapacity;
            out.healthValid = YES;
            out.healthPct = MIN(100.0, 100.0 * (double)fullCap / (double)_designCapacity);
        }
        if (out.batteryInstalled && regInt(batt, @kIOPMPSCycleCountKey, &cycles) && cycles >= 0) {
            out.cyclesValid = YES;
            out.cycleCount = (unsigned)cycles;
        }
    }
    // Every read, so the menu bar and the panel judge fast charging alike.
    NSDictionary *adapter = out.online ? ErhaiRegProperty(batt, @kIOPMPSAdapterDetailsKey) : nil;
    if ([adapter isKindOfClass:[NSDictionary class]]) {
        ErhaiRegInt(adapter[@kIOPMPSAdapterDetailsWattsKey], &adapterWatts);
        NSString *desc = ErhaiRegString(adapter[@kIOPMPSAdapterDetailsDescriptionKey]);
        if (desc) snprintf(out.adapterDescription, sizeof(out.adapterDescription), "%s", desc.UTF8String);
    }

    if (!full && !out.online && !hasBatt && load <= 0) {
        int64_t v=0, a=0;
        if (regInt(batt, @kIOPMPSVoltageKey, &v) &&
            (regInt(batt, @"InstantAmperage", &a) || regInt(batt, @kIOPMPSAmperageKey, &a))) {
            out.voltageMv = (int)v;
            out.amperageMa = (int)a;
        }
    }
    if (_sheng) {
        char buf[4096];
        int mv, ma;
        nuRead("kern.unixnu_charger_diag",buf,sizeof buf);
        const char *line = nuLine(buf,"battery: ");
        int cycle = nuField(line,"cyc=",INT_MAX);
        double now = NSProcessInfo.processInfo.systemUptime;
        BOOL ready = nuGaugeReady(&_gauge,out.online,cycle,now);
        if (!out.online && load <= 0 && !(hasBatt && pbatt < 0)) {
            if (ready && nuDischarge(line,&mv,&ma)) {
                out.voltageMv = mv;
                out.amperageMa = ma;
                out.sampleAge = (unsigned)(now-_gauge.since);
                hasBatt = NO;
            } else if (cycle >= 0 || out.amperageMa >= 0 || out.voltageMv <= 0) {
                out.waitingLoad = YES;
            }
        }
        if (out.online && (!hasPin || pin < 0) && nuInput(buf,&mv,&ma)) {
            out.inputMv = mv;
            out.inputMa = ma;
            pin = ((int64_t)mv * ma + 500) / 1000;
            hasPin = YES;
            out.inputEstimated = YES;
        }
    }
    out.inputKnown = hasPin && pin >= 0;
    if (_sheng && adapterWatts > 0 && adapterWatts <= 300)
        out.ratedW = (int)adapterWatts;
    out.batteryWattsKnown = !out.waitingLoad && (hasBatt || (out.voltageMv > 0 && (hasCurrent || out.amperageMa != 0)));
    out.batteryW = hasBatt ? (double)pbatt / 1000.0 : (double)out.voltageMv * out.amperageMa / 1e6;
    if (out.online) out.inputW = out.inputKnown ? (double)pin / 1000.0 : 0;
    out.loadW = load > 0 ? (double)load / 1000.0 : (!out.online && out.batteryW < 0 ? -out.batteryW : 0.0);
    if (!out.online) {
        if (out.waitingLoad || out.loadW <= 0) {
            out.waitingLoad = YES;
            out.loadW = 0;
        } else out.estimatedLoad = load <= 0;
    }
    // Fallback ETA estimation with EMA smoothing when the driver omits AvgTimeToFull / TimeRemaining.
    if (full && out.batteryInstalled && out.percentValid) {
        if (out.online != _lastPowerOnline || out.charging != _lastPowerCharging) {
            _emaChargeMin = 0.0;
            _emaDischargeMin = 0.0;
            _lastPowerOnline = out.online;
            _lastPowerCharging = out.charging;
        }
        double capMah = out.fullMah > 0 ? (double)out.fullMah : (double)out.designMah;
        if (out.online && out.charging && out.timeToFullMin == 0 && out.percent < 100 && capMah > 0.0) {
            double rateMa = out.amperageMa > 0 ? (double)out.amperageMa
                : (out.batteryWattsKnown && out.batteryW > 0.0 && out.voltageMv > 0
                   ? out.batteryW * 1e6 / (double)out.voltageMv : 0.0);
            if (rateMa >= 150.0) {
                double remPct = (double)(100 - out.percent);
                double remMah = capMah * (remPct / 100.0);
                // Simple CV tail taper factor for the >80% charging region.
                double cvFactor = out.percent >= 80 ? 1.0 + 0.35 * ((double)(out.percent - 80) / 20.0) : 1.08;
                double rawMin = (remMah / rateMa) * 60.0 * cvFactor;
                if (rawMin >= 1.0 && rawMin <= 1800.0) {
                    _emaChargeMin = _emaChargeMin > 0.0 ? (_emaChargeMin * 0.72 + rawMin * 0.28) : rawMin;
                    out.timeToFullMin = (unsigned)llround(_emaChargeMin);
                    out.timeToFullEstimated = YES;
                }
            }
        } else if (!out.online && !out.waitingLoad && out.timeToEmptyMin == 0 && out.percent > 0 && capMah > 0.0) {
            double drainMa = out.amperageMa < 0 ? (double)(-out.amperageMa)
                : (out.batteryWattsKnown && out.batteryW < 0.0 && out.voltageMv > 0
                   ? (-out.batteryW) * 1e6 / (double)out.voltageMv : 0.0);
            if (drainMa >= 100.0) {
                double remMah = capMah * ((double)out.percent / 100.0);
                double rawMin = (remMah / drainMa) * 60.0;
                if (rawMin >= 1.0 && rawMin <= 4800.0) {
                    _emaDischargeMin = _emaDischargeMin > 0.0 ? (_emaDischargeMin * 0.72 + rawMin * 0.28) : rawMin;
                    out.timeToEmptyMin = (unsigned)llround(_emaDischargeMin);
                    out.timeToEmptyEstimated = YES;
                }
            }
        }
    }
    NSString *marker = _profile.fastChargeMarker;
    out.fastCharging = out.online && out.batteryInstalled &&
                       (out.charging && (out.inputW >= 18.0 ||
                        (marker.length > 0 && strcasestr(out.adapterDescription, marker.UTF8String))));
    return out;
}

@end
