// SPDX-License-Identifier: BSD-2-Clause-Patent
// Retina offscreen CGImage renderer for the ErhaiStatus menu bar item
// Two compact rows, fixed column widths and appearance-aware colors.
#import "MenuBarRenderer.h"
#import "StatusFormat.h"
#include <math.h>
#include <string.h>

static const CGFloat kBarHeight       = 22.0;
static const CGFloat kOuterMarginX = 2, kGap = 4;
static const CGFloat kMetric = 26, kNetwork = 26, kPower = 26, kNetworkPowerGap = 2;

static NSString *batteryText(ErhaiPowerSample p) {
    return p.percentValid ? ErhaiPercent(p.percent) : @"--";
}

// What the power item shows: the charger's input while plugged in, else the system's draw.
static NSString *barPower(ErhaiPowerSample power) {
    return power.valid && !power.waitingLoad && (!power.online || power.inputKnown) ? ErhaiWatts(power.online ? power.inputW : power.loadW) : @"--";
}

static NSImage *makeBarSymbol(NSString *name, CGFloat ptSize, NSFontWeight weight, NSImageSymbolScale scale) {
    NSImageSymbolConfiguration *cfg =
        [NSImageSymbolConfiguration configurationWithPointSize:ptSize weight:weight scale:scale];
    NSImage *img = [[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil]
                    imageWithSymbolConfiguration:cfg];
    img.template = YES;
    return img;
}

@implementation ErhaiMenuBarRenderer {
    NSFont *_font, *_wattFont;
    NSImage *_gaugeIcon;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _wattFont = [NSFont monospacedDigitSystemFontOfSize:8.5 weight:NSFontWeightSemibold];
    _font = [NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightSemibold];
    _gaugeIcon = makeBarSymbol(@"gauge.with.dots.needle.33percent", 13, NSFontWeightRegular, NSImageSymbolScaleMedium);
    _gpuBusy = -1;
    _fps = -1;
    return self;
}

static BOOL showsPower(ErhaiPrefs prefs, ErhaiPowerSample power) {
    return prefs.flags[ErhaiFlagBarPower] && (power.online || prefs.flags[ErhaiFlagBarPowerOnBattery]);
}

- (NSString *)signatureForPrefs:(ErhaiPrefs)prefs
                            cpu:(ErhaiCpuSample)cpu
                         memory:(ErhaiMemSample)mem
                        network:(ErhaiNetSample)net
                          power:(ErhaiPowerSample)power {
    char rxBuf[24] = "0K";
    char txBuf[24] = "0K";
    BOOL txDominant = NO;
    BOOL showNet = prefs.flags[ErhaiFlagBarNetwork];
    if (showNet && net.valid) {
        nu_bar_rate(net.rxBytesPerSec, rxBuf, sizeof(rxBuf));
        nu_bar_rate(net.txBytesPerSec, txBuf, sizeof(txBuf));
        txDominant = (net.txBytesPerSec > net.rxBytesPerSec && net.txBytesPerSec >= 1024ULL);
    }
    BOOL showCpu = prefs.flags[ErhaiFlagBarCpu], showMem = prefs.flags[ErhaiFlagBarMemory];
    BOOL showPwr = showsPower(prefs, power);
    return [NSString stringWithFormat:@"G%d:%d:F%d:%d:T%d|ND%d|C%d:%@|M%d:%@|N%d:%d:%d:%s:%s|P%d:%d:%d:%@:%@",
            prefs.flags[ErhaiFlagBarGPU], prefs.flags[ErhaiFlagBarGPU] ? _gpuBusy : -1,
            prefs.flags[ErhaiFlagBarFPS], prefs.flags[ErhaiFlagBarFPS] ? _fps : -1,
            prefs.flags[ErhaiFlagTintValues], prefs.flags[ErhaiFlagBarNetDualStacked],
            showCpu, showCpu && cpu.valid ? ErhaiPercent(cpu.totalPercent) : @"",
            showMem, showMem && mem.valid ? ErhaiPercent(mem.usedPercent) : @"",
            showNet, showNet && net.proxyEnabled, txDominant, rxBuf, txBuf,
            showPwr, showPwr && power.online, prefs.flags[ErhaiFlagBarBolt], showPwr ? batteryText(power) : @"", showPwr ? barPower(power) : @""];
}

static void drawTintedIcon(CGContextRef cgCtx, NSImage *icon, CGRect rect, CGColorRef fgColor) {
    CGContextSaveGState(cgCtx);
    CGContextBeginTransparencyLayerWithRect(cgCtx, rect, NULL);
    [icon drawInRect:NSRectFromCGRect(rect)
            fromRect:NSZeroRect
           operation:NSCompositingOperationSourceOver
            fraction:1.0
      respectFlipped:YES
               hints:nil];
    CGContextSetBlendMode(cgCtx, kCGBlendModeSourceIn);
    CGContextSetFillColorWithColor(cgCtx, fgColor);
    CGContextFillRect(cgCtx, rect);
    CGContextEndTransparencyLayer(cgCtx);
    CGContextRestoreGState(cgCtx);
}

// Pixel-aligned chip and layered memory glyphs.
static void drawMetricIcon(CGContextRef ctx, CGFloat center, int kind, NSColor *color) {
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, center, 0);
    CGContextSetFillColorWithColor(ctx, color.CGColor);
    if (kind == 2) {
        // Graphics card and cooling fan.
        CGContextFillRect(ctx, CGRectMake(-7,2,14,8));
        CGContextClearRect(ctx, CGRectMake(-6,3,12,6));
        CGContextFillEllipseInRect(ctx, CGRectMake(-5,3.5,5,5));
        CGContextClearRect(ctx, CGRectMake(-3.5,5,2,2));
        for (int i=0; i<3; i++) CGContextFillRect(ctx, CGRectMake(1,4+i*1.5,4,1));
        CGContextFillRect(ctx, CGRectMake(-4,10,7,1));
    } else if (kind == 1) {
        CGContextSetStrokeColorWithColor(ctx, color.CGColor);
        CGContextSetLineWidth(ctx, 1.4);
        CGContextSetLineCap(ctx, kCGLineCapRound);
        CGContextSetLineJoin(ctx, kCGLineJoinRound);
        const CGPoint top[] = {{0,1},{6,3.25},{0,5.5},{-6,3.25}};
        CGContextAddLines(ctx, top, 4);
        CGContextClosePath(ctx);
        CGContextFillPath(ctx);
        for (int row=0; row<2; ++row) {
            CGFloat y = 5.75 + row*2.5;
            CGContextMoveToPoint(ctx, -5.5, y);
            CGContextAddLineToPoint(ctx, 0, y+2);
            CGContextAddLineToPoint(ctx, 5.5, y);
            CGContextStrokePath(ctx);
        }
    } else {
        CGContextFillRect(ctx, CGRectMake(-4,2,8,8));
        CGContextClearRect(ctx, CGRectMake(-3,3,6,6));
        CGContextFillRect(ctx, CGRectMake(-2,4,4,4));
        for (int x=-3; x<=3; x+=2) {
            CGContextFillRect(ctx, CGRectMake(x,1,1,1));
            CGContextFillRect(ctx, CGRectMake(x,10,1,1));
            CGContextFillRect(ctx, CGRectMake(-5,x+6,1,1));
            CGContextFillRect(ctx, CGRectMake(4,x+6,1,1));
        }
    }
    CGContextRestoreGState(ctx);
}

static void drawBatteryBolt(CGContextRef ctx, CGFloat center, int percent, NSColor *ink) {
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, center, .75);
    const CGPoint bolt[] = {{-.5,0},{4,0},{1,3.75},{5,3.75},{-2,10},{-4,10},{-1.5,6},{-5,6}};
    CGContextSetLineJoin(ctx,kCGLineJoinRound);
    CGContextSetLineWidth(ctx,.75);
    CGContextSetStrokeColorWithColor(ctx,[ink colorWithAlphaComponent:.75].CGColor);
    CGContextAddLines(ctx,bolt,sizeof bolt / sizeof bolt[0]);
    CGContextClosePath(ctx);
    CGContextStrokePath(ctx);
    CGContextAddLines(ctx,bolt,sizeof bolt / sizeof bolt[0]);
    CGContextClosePath(ctx);
    CGContextClip(ctx);
    CGContextSetFillColorWithColor(ctx,[ink colorWithAlphaComponent:.09].CGColor);
    CGContextFillRect(ctx,CGRectMake(-5,0,10,10));
    CGFloat h = MIN(100,MAX(0,percent)) / 10.;
    CGContextSetFillColorWithColor(ctx,ink.CGColor);
    CGContextFillRect(ctx,CGRectMake(-5,10-h,10,h));
    CGContextRestoreGState(ctx);
}

static CGImageRef _Nullable createOffscreenBarImage(
    CGFloat width, CGFloat height, CGFloat scale, NSAppearance *_Nullable appearance,
    void (^drawBlock)(CGContextRef cgCtx, NSColor *fgColor)) {
    if (!isfinite(width) || !isfinite(height) || !isfinite(scale) ||
        width <= 0.0 || height <= 0.0 || scale < 1.0) return NULL;
    size_t pxW = (size_t)llround(width * scale);
    size_t pxH = (size_t)llround(height * scale);
    if (pxW == 0 || pxH == 0) return NULL;

    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!cs) return NULL;
    CGContextRef cgCtx = CGBitmapContextCreate(
        NULL, pxW, pxH, 8, 0, cs,
        (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(cs);
    if (!cgCtx) return NULL;

    // Match AppKit flipped:YES coordinates (origin at top-left in points).
    CGContextTranslateCTM(cgCtx, 0.0, (CGFloat)pxH);
    CGContextScaleCTM(cgCtx, scale, -scale);

    NSGraphicsContext *gc = [NSGraphicsContext graphicsContextWithCGContext:cgCtx flipped:YES];
    if (!gc) { CGContextRelease(cgCtx); return NULL; }
    NSGraphicsContext *prevGC = [NSGraphicsContext currentContext];
    [NSGraphicsContext setCurrentContext:gc];

    NSAppearance *effective = appearance ?: [NSAppearance currentDrawingAppearance];
    [effective performAsCurrentDrawingAppearance:^{ drawBlock(cgCtx, [NSColor labelColor]); }];

    [NSGraphicsContext setCurrentContext:prevGC];
    CGImageRef image = CGBitmapContextCreateImage(cgCtx);
    CGContextRelease(cgCtx);
    return image;
}

- (nullable CGImageRef)createBarCGImageForPrefs:(ErhaiPrefs)prefs
                                            cpu:(ErhaiCpuSample)cpu
                                         memory:(ErhaiMemSample)mem
                                        network:(ErhaiNetSample)net
                                          power:(ErhaiPowerSample)power
                                     appearance:(nullable NSAppearance *)appearance
                                          scale:(CGFloat)scale
                                       outWidth:(CGFloat *)outWidth {
    BOOL showCpu = prefs.flags[ErhaiFlagBarCpu], showMem = prefs.flags[ErhaiFlagBarMemory];
    BOOL showNet = prefs.flags[ErhaiFlagBarNetwork], dual = prefs.flags[ErhaiFlagBarNetDualStacked];
    BOOL showPowerNow = showsPower(prefs, power);
    BOOL gpu = prefs.flags[ErhaiFlagBarGPU], showFps = prefs.flags[ErhaiFlagBarFPS], tint = prefs.flags[ErhaiFlagTintValues];
    int busy = _gpuBusy;
    int fps = _fps;
    if (!gpu && !showFps && !showCpu && !showMem && !showNet && !showPowerNow) {
        NSImage *icon = _gaugeIcon;
        NSSize isz = icon.size;
        CGFloat totalWidth = ceil(isz.width) + 2.0 * kOuterMarginX;
        if (outWidth) *outWidth = totalWidth;
        return createOffscreenBarImage(totalWidth, kBarHeight, scale, appearance,
                                       ^(CGContextRef cgCtx, NSColor *fgColor) {
            CGRect r = CGRectMake((totalWidth - isz.width) * 0.5, (kBarHeight - isz.height) * 0.5, isz.width, isz.height);
            drawTintedIcon(cgCtx, icon, r, fgColor.CGColor);
        });
    }

    unsigned count = gpu + showFps + showCpu + showMem + showNet + showPowerNow;
    CGFloat trim = showNet && showPowerNow ? kGap - kNetworkPowerGap : 0;
    CGFloat width = 2*kOuterMarginX - trim + (count-1)*kGap + (gpu+showFps+showCpu+showMem)*kMetric
                    + showNet*kNetwork + showPowerNow*kPower;
    if (outWidth) *outWidth = width;
    NSFont *font = _font, *wattFont = _wattFont;
    return createOffscreenBarImage(width, kBarHeight, scale, appearance, ^(CGContextRef ctx, NSColor *fg) {
        BOOL dark = [[[NSAppearance currentDrawingAppearance] bestMatchFromAppearancesWithNames:
                      @[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]] isEqual:NSAppearanceNameDarkAqua];
        NSColor *gray = [NSColor colorWithWhite:dark ? .82 : .31 alpha:1];
        NSColor *green = dark ? [NSColor colorWithSRGBRed:.20 green:1.0 blue:.41 alpha:1]
                              : [NSColor colorWithSRGBRed:.04 green:.79 blue:.27 alpha:1];
        NSColor *red = dark ? [NSColor colorWithSRGBRed:1 green:.42 blue:.40 alpha:1]
                            : [NSColor colorWithSRGBRed:.81 green:.10 blue:.13 alpha:1];
        NSColor *blue = dark ? [NSColor colorWithSRGBRed:.36 green:.74 blue:1 alpha:1]
                             : [NSColor colorWithSRGBRed:.02 green:.35 blue:.79 alpha:1];
        __block CGFloat x = kOuterMarginX;
        void (^line)(NSString *,CGFloat,CGFloat,NSColor *) = ^(NSString *str, CGFloat w, CGFloat cy, NSColor *color) {
            BOOL watts = [str hasSuffix:@" W"];
            NSDictionary *attrs = @{NSFontAttributeName:watts ? wattFont : font, NSForegroundColorAttributeName:color};
            NSSize size = [str sizeWithAttributes:attrs];
            CGFloat fit = MIN(1., (watts ? w-2 : w) / MAX(1.,size.width));
            CGFloat vertical = watts ? fit : 1.;
            CGContextSaveGState(ctx);
            CGContextTranslateCTM(ctx, round((x+(w-size.width*fit)/2)*scale)/scale,
                                  round((cy-size.height*vertical/2)*scale)/scale);
            CGContextScaleCTM(ctx, fit, vertical);
            [str drawAtPoint:NSZeroPoint withAttributes:attrs];
            CGContextRestoreGState(ctx);
        };
        void (^metric)(int,BOOL,double) = ^(int kind,BOOL valid,double pct) {
            long long n = valid ? llround(erhai_clamp_percent(pct)) : 0;
            NSColor *ink = n >= 80 ? red : n >= 40 ? green : gray;
            drawMetricIcon(ctx,x+kMetric/2,kind,ink);
            line(valid ? ErhaiPercent(pct) : @"--",kMetric,16.5,tint ? ink : fg);
            x += kMetric+kGap;
        };
        if (showCpu) metric(NO,cpu.valid,cpu.totalPercent);
        if (gpu) metric(2,busy>=0,busy);
        if (showFps) {
            NSColor *ink = fps > 0 ? green : gray;
            line(@"FPS",kMetric,5.5,ink);
            line(fps >= 0 ? [NSString stringWithFormat:@"%d",fps] : @"--",kMetric,16.5,tint ? ink : fg);
            x += kMetric+kGap;
        }
        if (showMem) metric(YES,mem.valid,mem.usedPercent);
        if (showNet) {
            NSColor *proxy = dark ? [NSColor colorWithSRGBRed:.82 green:.66 blue:1 alpha:1]
                                  : [NSColor colorWithSRGBRed:.43 green:.16 blue:.74 alpha:1];
            char rx[24]="0K", tx[24]="0K";
            if (net.valid) {
                nu_bar_rate(net.rxBytesPerSec,rx,sizeof rx);
                nu_bar_rate(net.txBytesPerSec,tx,sizeof tx);
            }
            BOOL up = net.valid && net.txBytesPerSec > net.rxBytesPerSec && net.txBytesPerSec >= 1024;
            for (int i=0; i<(dual ? 2 : 1); ++i) {
                BOOL upload = dual ? i==0 : up;
                const char *rate = upload ? tx : rx;
                NSString *str = @(rate);
                line(str,kNetwork,dual ? 5.5+11*i : 11,net.proxyEnabled ? proxy : (strcmp(rate,"0K") ? fg : gray));
            }
            x += kNetwork+kGap-trim;
        }
        if (showPowerNow) {
            NSColor *ink = power.online ? green : blue;
            if (prefs.flags[ErhaiFlagBarBolt] && power.percentValid)
                drawBatteryBolt(ctx,x+kPower/2,power.percent,ink);
            else line(batteryText(power),kPower,5.5,tint ? ink : fg);
            line(barPower(power),kPower,16.5,tint ? ink : fg);
        }
    });
}

@end
