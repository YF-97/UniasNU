// SPDX-License-Identifier: BSD-2-Clause-Patent
#import <AppKit/AppKit.h>
#import "SystemMetrics.h"
#import "Prefs.h"

@interface NUOverviewView : NSView
@property(nonatomic, copy) NSString *osLabel;
@property(nonatomic, copy) void (^onDetails)(void);
@property(nonatomic, copy) void (^onCustomize)(void);
@property(nonatomic, copy) void (^onMenu)(NSView *);
@property(nonatomic, copy) void (^onResize)(void);
- (CGFloat)arrange:(ErhaiPrefs)prefs;
- (void)recordPower:(ErhaiPowerSample)power at:(double)stamp;
- (void)resetHistory;
- (void)refresh:(ErhaiCpuSample)cpu memory:(ErhaiMemSample)memory network:(ErhaiNetSample)network
        details:(ErhaiPanelDetails)details power:(ErhaiPowerSample)power;
@end
