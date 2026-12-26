// SPDX-License-Identifier: BSD-2-Clause-Patent
// Synthetic samples here only. No app mode can inject these into the monitor.
#import "StatusPopoverView.h"
#import "NUOverviewView.h"
#import "NUTrace.h"
#include <assert.h>

static void mathChecks(void) {
    assert(nuBusyPercent((NUTicks){0},(NUTicks){20,8,2,70})==30);
    assert(isnan(nuBusyPercent((NUTicks){0},(NUTicks){0})));
    assert(nuBusyPercent((NUTicks){.user=UINT32_MAX},(NUTicks){0,0,0,1})==50);
    NUTrace h={0};
    for (int i=0;i<600;i++) nuAppend(&h,NUSystem,i,i);
    assert(h.count==NUCapacity && nuAt(&h,0).stamp==299);
    nuAppend(&h,NUSystem,599.3,7);
    assert(h.count==NUCapacity && nuAt(&h,300).watts==7);
    nuAppend(&h,NUInput,600,21);
    assert(h.count==1 && nuAt(&h,0).watts==21);
    nuAppend(&h,NUInput,601,NAN);
    assert(isnan(nuAt(&h,1).watts));
    nuAppend(&h,NUInput,631,12);
    assert(h.count==1);
    nuAppend(&h,NUUnknown,632,0);
    assert(!h.count);
    nuAppend(&h,NUSystem,700,2);
    nuAppend(&h,NUSystem,710,4);
    nuAppend(&h,NUSystem,711,6);
    NUWindow w=nuWindow(&h,60);
    assert(w.seconds==11 && w.peak==6 && fabs(w.mean-35./11)<1e-8);
    assert(nuWindow(&h,1).mean==5);
    nuAppend(&h,NUSystem,712,NAN);
    nuAppend(&h,NUSystem,713,30);
    assert(isnan(nuWindow(&h,2).mean));
    assert(nuWindow(&h,60).seconds==11);
}

static NSButton *button(NSView *v,SEL action) {
    for (NSView *item in v.subviews) {
        if ([item isKindOfClass:NSButton.class] && [(NSButton *)item action]==action) return (NSButton *)item;
        NSButton *found=button(item,action);
        if (found) return found;
    }
    return nil;
}
static void tap(NSView *v,NSString *action) {
    NSButton *b=button(v,NSSelectorFromString(action));
    assert(b && !b.hidden && [NSApp sendAction:b.action to:b.target from:b]);
}

static void draw(BOOL dark, BOOL connected, BOOL missing, NSString *path) {
    NSApp.appearance=[NSAppearance appearanceNamed:dark?NSAppearanceNameDarkAqua:NSAppearanceNameAqua];
    ErhaiPanelModel *m=[ErhaiPanelModel new];
    m.sheng=YES; m.deviceName=@"Unias NU · Xiaomi Pad 6S Pro"; m.deviceSymbol=@"ipad.landscape";
    m.macOSLabel=@"macOS 27.3"; m.clusterNames=@[@"1× X3",@"4× A7xx",@"3× A510"];
    m.gpuName=@"Adreno 740"; m.controls=@[]; m.author=@"@yf-97";
    ErhaiPrefStore *prefs=[[ErhaiPrefStore alloc] initWithProfileDefaults:@{
        @"ShowPanelCompute":@YES,@"ShowPanelPower":@YES,@"ShowPanelNetwork":@YES,@"ExpandAllDetails":@YES}];
    ErhaiStatusPopoverController *c=[[ErhaiStatusPopoverController alloc] initWithModel:m store:prefs];
    NSView *v=c.view;
    assert(c.detailsNeeded & ErhaiDetailScreen);
    assert(!(c.detailsNeeded & ErhaiDetailAddresses));
    ErhaiCpuSample cpu={.valid=YES,.totalPercent=38.5,.logicalCount=8,.corePercent={12,24,18,43,68,51,29,63}};
    ErhaiMemSample mem={.valid=YES,.totalBytes=12165495111ULL,.usedBytes=6947103722ULL,.usedPercent=57.1};
    ErhaiNetSample net={.valid=YES,.activeLink=YES,.rxBytesPerSec=13997026,.txBytesPerSec=380125};
    ErhaiPanelDetails details={.clusterCount=3,.available=ErhaiAvailableClusterFreq|ErhaiAvailableCpuTemp,
        .cpuTempValid=YES,.cpuTempC=56,.gpuTempValid=YES,.gpuTempC=48,
        .gpuLevel=5,.gpuBusyValid=YES,.gpuBusy=32,.displayValid=YES,.displayRefreshHz=120,
        .displayWidthPx=3048,.displayHeightPx=2032};
    details.clusters[0]=(ErhaiClusterInfo){.freqValid=YES,.mhz=2592,.temp=56};
    details.clusters[1]=(ErhaiClusterInfo){.freqValid=YES,.mhz=1728,.temp=51};
    details.clusters[2]=(ErhaiClusterInfo){.freqValid=YES,.mhz=1017,.temp=42};
    ErhaiPowerSample p={.valid=YES,.batteryInstalled=YES,.online=connected,.charging=connected,
        .inputEstimated=connected,.inputKnown=connected,.estimatedLoad=!connected,.batteryWattsKnown=YES,
        .temperatureValid=YES,.temperatureC=34.2,.healthValid=YES,.healthPct=96,
        .timeToFullMin=connected?43:0,.timeToEmptyMin=connected?0:301,
        .percentValid=YES,.percent=connected?57:82,.batteryW=connected?15.2:-6.4};
    if (!missing) {
        for(int i=0;i<=300;i++) {
            double pulse=sin(i*.42)*.55+sin(i*.114)*.54+cos(i*1.78)*.32;
            for(int k=0;k<5;k++) {
                double dx=(i-249-k*13)/(k%2?3.:1.25);
                pulse+=exp(-dx*dx)*(k==2?4.9:2.15);
            }
            p.loadW=5.5+pulse;
            p.inputW=22+2*pulse;
            [c recordPower:p at:i];
        }
    } else {
        cpu=(ErhaiCpuSample){0}; mem=(ErhaiMemSample){0}; net=(ErhaiNetSample){0};
        p=(ErhaiPowerSample){.valid=YES,.waitingLoad=YES}; details=(ErhaiPanelDetails){0};
    }
    double h[]={24,28,43,31};
    [c updateWithCpu:cpu cpuSparkline:h cpuCount:4 memory:mem details:details network:net rxSparkline:h
         txSparkline:h netCount:4 power:p thermalState:NSProcessInfoThermalStateNominal];
    CGFloat height=v.frame.size.height;
    tap(v,@"expand:");
    assert(v.frame.size.height>height);
    if (!connected) tap(v,@"expand:");
    tap(v,@"changeRange:"); tap(v,@"changeRange:");
    if (path) assert([[c snapshotPNG] writeToFile:path atomically:YES]);
    tap(v,@"custom:"); assert(c.isCustomizeMode);
    c.customizeMode=NO;
    tap(v,@"detail:"); assert(!(c.detailsNeeded & ErhaiDetailScreen));
    [c resetPowerHistory];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication]; mathChecks();
        NSString *dir=NSProcessInfo.processInfo.environment[@"NU_SNAPSHOTS"];
        draw(YES,NO,NO,[dir stringByAppendingPathComponent:@"dark.png"]);
        draw(NO,YES,NO,[dir stringByAppendingPathComponent:@"light.png"]);
        draw(YES,NO,YES,[dir stringByAppendingPathComponent:@"waiting.png"]);
        puts("Overview sampling, navigation and snapshots passed");
    }
    return 0;
}
