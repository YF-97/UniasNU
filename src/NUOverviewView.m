// SPDX-License-Identifier: BSD-2-Clause-Patent
#import "NUOverviewView.h"
#import "StatusFormat.h"
#import "NUTrace.h"

// Fixed-width native overview. The only redraws are samples, appearance and input.
static NSColor *rgb(unsigned v) {
    return [NSColor colorWithSRGBRed:((v>>16)&255)/255. green:((v>>8)&255)/255. blue:(v&255)/255. alpha:1];
}
static NSColor *alpha(NSColor *c, CGFloat a) { return [c colorWithAlphaComponent:a]; }
static NSBezierPath *roundRect(NSRect r, CGFloat radius) {
    return [NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius];
}
static void fill(NSRect r, CGFloat radius, NSColor *c) {
    [c setFill]; [roundRect(r,radius) fill];
}
static void wash(NSRect r, CGFloat radius, NSColor *a, NSColor *b, CGFloat angle) {
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:a endingColor:b];
    [gradient drawInBezierPath:roundRect(r,radius) angle:angle];
}
static void line(CGFloat x,CGFloat y,CGFloat w,CGFloat h, NSColor *c) {
    [c setFill]; NSRectFillUsingOperation(NSMakeRect(x,y,w,h),NSCompositingOperationSourceOver);
}
// Draw centered vertically, with a size cap for long localized readings.
static CGFloat label(NSString *s, CGFloat x, CGFloat y, CGFloat width, CGFloat size,
                     NSFontWeight weight, NSColor *color, CGFloat align) {
    if (!s || width<=0) return 0;
    NSFont *font = [NSFont monospacedDigitSystemFontOfSize:size weight:weight];
    NSDictionary *attrs = @{NSFontAttributeName:font, NSForegroundColorAttributeName:color};
    NSSize bounds = [s sizeWithAttributes:attrs];
    if (bounds.width>width) {
        font = [NSFont monospacedDigitSystemFontOfSize:size*width/bounds.width weight:weight];
        attrs = @{NSFontAttributeName:font, NSForegroundColorAttributeName:color};
        bounds = [s sizeWithAttributes:attrs];
    }
    [s drawAtPoint:NSMakePoint(round(2*(x+(width-bounds.width)*align))*.5,round(2*y-bounds.height)*.5)
     withAttributes:attrs];
    return bounds.width;
}
static void glyph(NSString *name, CGFloat x, CGFloat y, CGFloat size, NSColor *color) {
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    if (!img) return;
    img = [img imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:size weight:NSFontWeightSemibold]];
    NSSize sz = img.size;
    NSRect dst = NSMakeRect(round(x-sz.width/2),round(y-sz.height/2),sz.width,sz.height);
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextBeginTransparencyLayer(ctx,NULL);
    [img drawInRect:dst fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    [color setFill]; NSRectFillUsingOperation(dst,NSCompositingOperationSourceIn);
    CGContextEndTransparencyLayer(ctx);
}
static NSColor *ink(BOOL dark) { return rgb(dark?0xf3f8ff:0x152237); }
static NSColor *sub(BOOL dark) { return rgb(dark?0xb0c1d4:0x526480); }
static NSColor *mint(BOOL dark) { return rgb(dark?0x53edbe:0x007b62); }
static NSColor *blue(BOOL dark) { return rgb(dark?0x70c8ff:0x0869ba); }
static NSColor *iris(BOOL dark) { return rgb(dark?0xc0abff:0x7250c6); }
static NSColor *muted(BOOL dark) { return alpha(ink(dark),dark?0.095:0.08); }
static void tile(NSRect r, BOOL dark) {
    fill(r,17,dark?alpha(rgb(0xb8d9ff),.087):alpha(rgb(0xffffff),.80));
    NSBezierPath *edge = roundRect(NSInsetRect(r,.25,.25),17);
    [alpha(dark?rgb(0xe1f6ff):rgb(0x50678b),dark?.13:.15) setStroke];
    edge.lineWidth=.5; [edge stroke];
}
static NSString *watts(double value) { return [NSString stringWithFormat:@"%.1f",value]; }
static const NSFontWeight strong = 0.3, medium = 0.23, nuRegular = 0;

// Transparent, keyboard-accessible action targets sit over the drawn labels.
@interface NUHit : NSButton
@end
@implementation NUHit
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    if (self.highlighted) fill(self.bounds,10,alpha(NSColor.labelColor,.085));
}
- (void)resetCursorRects { [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor]; }
@end

@implementation NUOverviewView {
    ErhaiCpuSample _cpu;
    ErhaiPanelDetails _info;
    ErhaiPowerSample _p;
    ErhaiNetSample _net;
    ErhaiMemSample _mem;
    NUTrace _trace;
    BOOL _expandedPower, _longRange, _useSnapshot;
    NUHit *_range, *_expand, *_all;
    NSRect _power, _processor, _network;
    CGFloat _bottom;
}
- (BOOL)isFlipped { return YES; }
- (NUHit *)hit:(NSRect)r title:(NSString *)s action:(SEL)action {
    NUHit *b = [[NUHit alloc] initWithFrame:r];
    b.bordered=NO; b.title=@""; b.target=self; b.action=action;
    b.toolTip=s; b.accessibilityLabel=s; [self addSubview:b];
    return b;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self=[super initWithFrame:frame])) return nil;
    [self hit:NSMakeRect(276,12,32,34) title:L(@"live.custom") action:@selector(custom:)];
    [self hit:NSMakeRect(314,12,32,34) title:L(@"header.more.tip") action:@selector(menu:)];
    _range=[self hit:NSZeroRect title:L(@"live.range") action:@selector(changeRange:)];
    _expand=[self hit:NSZeroRect title:L(@"live.toggle") action:@selector(expand:)];
    _all=[self hit:NSZeroRect title:L(@"live.detail") action:@selector(detail:)];
    return self;
}
- (void)custom:(id)sender { (void)sender; if(self.onCustomize) self.onCustomize(); }
- (void)menu:(id)sender { if(self.onMenu) self.onMenu(sender); }
- (void)detail:(id)sender { (void)sender; if(self.onDetails) self.onDetails(); }
- (void)expand:(id)sender {
    (void)sender; _expandedPower=!_expandedPower;
    if (self.onResize) self.onResize();
}
- (void)changeRange:(id)sender { (void)sender; _longRange=!_longRange; self.needsDisplay=YES; }
- (CGFloat)arrange:(ErhaiPrefs)prefs {
    CGFloat y=59;
    _power=_processor=_network=NSZeroRect;
    if (prefs.flags[ErhaiFlagPanelPower]) {
        _power=NSMakeRect(12,y,336,_expandedPower?220:166);
        y+=_power.size.height+9;
    }
    _range.hidden=_expand.hidden=NSIsEmptyRect(_power);
    if (_range.hidden) [self resetHistory];
    _expand.frame=NSMakeRect(12,59,336,80);
    _range.frame=NSMakeRect(17,59+132,99,32);
    if (prefs.flags[ErhaiFlagPanelCompute]) {
        _processor=NSMakeRect(12,y,336,179); y+=179+9+89+9;
    }
    if (prefs.flags[ErhaiFlagPanelNetwork]) {
        _network=NSMakeRect(12,y,336,48); y+=57;
    }
    _bottom=y;
    _all.frame=NSMakeRect(210,y,138,34);
    self.needsDisplay=YES;
    return y+42;
}
- (void)resetHistory { _trace.count=0; }
static NUStream kind(ErhaiPowerSample p) {
    if (!p.valid) return NUUnknown;
    if (p.online) return p.inputEstimated?NUInputEstimate:NUInput;
    return p.estimatedLoad?NUEstimate:NUSystem;
}
static double reading(ErhaiPowerSample p) {
    if (!p.valid || p.waitingLoad) return NAN;
    if (p.online) return p.inputKnown?p.inputW:NAN;
    return p.loadW>0?p.loadW:NAN;
}
- (void)recordPower:(ErhaiPowerSample)p at:(double)stamp {
    nuAppend(&_trace,kind(p),stamp,reading(p));
}
- (void)refresh:(ErhaiCpuSample)cpu memory:(ErhaiMemSample)memory network:(ErhaiNetSample)network
        details:(ErhaiPanelDetails)details power:(ErhaiPowerSample)power {
    _cpu=cpu; _mem=memory; _info=details; _p=power; _net=network;
    BOOL complete = _cpu.valid && _cpu.logicalCount==8;
    for (int i=0;i<8 && complete;i++) complete=isfinite(_cpu.corePercent[i]);
    _useSnapshot=!complete && details.coreSnapshotValid;
    if (_useSnapshot) {
        _cpu.logicalCount=8;
        _cpu.valid=YES;
        _cpu.totalPercent=0;
        for (int i=0;i<8;i++) {
            _cpu.corePercent[i]=details.coreSnapshot[i];
            _cpu.totalPercent+=details.coreSnapshot[i]/8;
        }
    }
    self.needsDisplay=YES;
}

- (void)drawHeader:(BOOL)dark {
    wash(NSMakeRect(16,13,34,34),11,rgb(0x27ceb6),rgb(0x1373e4),53);
    glyph(@"waveform.path.ecg",33,30,17,NSColor.whiteColor);
    label(@"Unias NU",60,21,185,15.5,strong,ink(dark),0);
    NSString *device=[NSString stringWithFormat:@"Xiaomi Pad 6S Pro  ·  %@",self.osLabel?:@"macOS"];
    label(device,60,40,207,10.5,nuRegular,sub(dark),0);
    for (int i=0;i<2;++i) {
        fill(NSMakeRect(277+38*i,14,30,30),15,muted(dark));
        glyph(i?@"ellipsis":@"slider.horizontal.3",292+38*i,29,13,ink(dark));
    }
}

// Use elapsed time on X, a common zero baseline on Y, and separate paths for gaps.
- (NUWindow)trend:(CGFloat)y tint:(NSColor *)tint dark:(BOOL)dark {
    double end = _trace.count ? nuAt(&_trace,_trace.count-1).stamp : 0;
    double span=_longRange?300:60;
    NUWindow window=nuWindow(&_trace,span);
    double peak=window.peak;
    unsigned first=window.first;
    CGFloat bottom=y+46;
    if (!isfinite(peak)) {
        label(L(@"live.waiting"),28,y+23,304,11,medium,sub(dark),.5);
        return window;
    }
    for (int i=0;i<3;i++) line(28,y+23*i,304,.5,alpha(tint,dark?.17:.20));
    double ceiling=fmax(1,peak*1.12);
    NSBezierPath *stroke=nil;
    NSPoint begin=NSZeroPoint, last=NSZeroPoint;
    for (unsigned i=first;i<_trace.count;i++) {
        NUPoint sample=nuAt(&_trace,i);
        if (!isfinite(sample.watts)) continue;
        last=NSMakePoint(28+304*(1-(end-sample.stamp)/span),bottom-46*sample.watts/ceiling);
        if (!stroke) {
            begin=last; stroke=[NSBezierPath bezierPath]; [stroke moveToPoint:begin];
        } else [stroke lineToPoint:last];
        if (i+1<_trace.count && isfinite(nuAt(&_trace,i+1).watts)) continue;
        if (last.x>begin.x) {
            NSBezierPath *fillPath=[stroke copy];
            [fillPath lineToPoint:NSMakePoint(last.x,bottom)];
            [fillPath lineToPoint:NSMakePoint(begin.x,bottom)]; [fillPath closePath];
            NSGradient *g=[[NSGradient alloc] initWithStartingColor:alpha(tint,.33) endingColor:alpha(tint,.01)];
            [NSGraphicsContext saveGraphicsState]; [fillPath addClip];
            [g drawFromPoint:NSMakePoint(0,y) toPoint:NSMakePoint(0,bottom) options:0];
            [NSGraphicsContext restoreGraphicsState];
            stroke.lineWidth=1.8; stroke.lineCapStyle=NSLineCapStyleRound;
            stroke.lineJoinStyle=NSLineJoinStyleRound;
            [tint setStroke]; [stroke stroke];
        } else fill(NSMakeRect(last.x-1.5,last.y-1.5,3,3),1.5,tint);
        stroke=nil;
    }
    if (isfinite(nuAt(&_trace,_trace.count-1).watts)) {
        fill(NSMakeRect(last.x-6,last.y-6,12,12),6,alpha(tint,.22));
        fill(NSMakeRect(last.x-3,last.y-3,6,6),3,tint);
    }
    return window;
}

- (void)drawPower:(BOOL)dark {
    CGFloat y=_power.origin.y;
    NSColor *accent=_p.online?blue(dark):mint(dark), *fg=ink(dark), *dim=sub(dark);
    tile(_power,dark);
    wash(_power,17,alpha(accent,dark?.11:.09),alpha(accent,0),-35);
    glyph(_p.online?@"bolt.fill":@"bolt.horizontal.fill",36,y+21,13,accent);
    NSString *type=_p.online?(_p.inputEstimated?L(@"live.inputEst"):L(@"live.input")):
                                  (_p.estimatedLoad?L(@"live.estimate"):L(@"live.power"));
    CGFloat tw=label(type,50,y+21,151,12.5,strong,fg,0);
    glyph(_expandedPower?@"chevron.up":@"chevron.down",60+tw,y+21,8.5,dim);
    if (_p.percentValid) {
        label(ErhaiPercent(_p.percent),254,y+21,46,13,strong,fg,1);
        NSRect r=NSMakeRect(306,y+15,24,12);
        NSBezierPath *body=roundRect(r,3.5); body.lineWidth=1;
        [alpha(accent,.85) setStroke]; [body stroke];
        fill(NSMakeRect(332,y+19,1.5,4),.75,accent);
        fill(NSMakeRect(308,y+17,.20*_p.percent,8),1.75,accent);
    }
    double w=reading(_p);
    CGFloat width=label(isfinite(w)?watts(w):@"—",26,y+55,134,37,strong,fg,0);
    label(@"W",32+width,y+62,28,16,medium,dim,0);
    unsigned minutes=_p.online?_p.timeToFullMin:_p.timeToEmptyMin;
    NSString *note=!_p.valid?L(@"live.missing"):
        _p.online?(_p.charging?L(@"live.charge"):L(@"live.supply")):L(@"live.onBattery");
    if (minutes && !_p.waitingLoad && (!_p.online || _p.charging))
        note=ErhaiTimeLeft(minutes,_p.online);
    else if (_p.temperatureValid && !_p.waitingLoad)
        note=[NSString stringWithFormat:@"%@  ·  %@",note,ErhaiTemp(_p.temperatureC)];
    label(note,166,y+56,166,11.5,medium,dim,1);
    NUWindow window=[self trend:y+80 tint:accent dark:dark];
    NSString *range=_longRange?L(@"live.five"):L(@"live.one");
    fill(NSMakeRect(26,y+136,73,21),10.5,alpha(accent,.12));
    label(range,29,y+146.5,48,10.5,medium,accent,.5);
    glyph(@"arrow.left.arrow.right",86,y+146.5,9,accent);
    if (isfinite(window.mean))
        label([NSString stringWithFormat:@"%@  %.1f W",L(@"live.mean"),window.mean],108,y+146,106,11,medium,dim,1);
    if (isfinite(window.peak))
        label([NSString stringWithFormat:@"%@  %.1f W",L(@"live.peak"),window.peak],224,y+146,108,11,medium,dim,1);
    if (!_expandedPower) return;
    line(28,y+165,304,.5,muted(dark));
    NSArray *names=@[L(@"live.battery"),L(@"live.cell"),L(@"live.health")];
    NSArray *values=@[_p.batteryWattsKnown?ErhaiWattsPrecise(_p.batteryW,YES):@"—",
        _p.temperatureValid?ErhaiTemp(_p.temperatureC):@"—",_p.healthValid?ErhaiPercent(_p.healthPct):@"—"];
    for (int i=0;i<3;i++) {
        label(names[i],19+110*i,y+180,102,10.5,medium,dim,.5);
        label(values[i],19+110*i,y+200,102,14,strong,fg,.5);
    }
}

- (void)drawCPU:(BOOL)dark {
    NSColor *fg=ink(dark), *dim=sub(dark);
    CGFloat y=_processor.origin.y;
    tile(_processor,dark);
    glyph(@"cpu",36,y+21,13,blue(dark));
    label(_useSnapshot?L(@"live.snapshot"):L(@"live.cpu"),50,y+21,120,12.5,strong,fg,0);
    if (_info.cpuTempValid)
        label(ErhaiTemp(_info.cpuTempC),172,y+21,96,12,medium,dim,1);
    label(_cpu.valid?ErhaiPercent(_cpu.totalPercent):@"—",271,y+20,61,17,strong,fg,1);

    // Physical groups from sheng cpufreq, mapped to Mach counter indices.
    // Avoid labelling any individual unmeasured core as asleep/offline.
    const unsigned sizes[]={3,4,1};
    const CGFloat origins[]={28,140,268}, widths[]={100,116,64};
    NSArray *names=@[L(@"live.small"),L(@"live.medium"),L(@"live.large")];
    NSColor *tints[]={mint(dark),blue(dark),iris(dark)};
    unsigned core=0;
    BOOL sample=_cpu.valid && _cpu.logicalCount==8;
    if (!sample) label(L(@"live.cpuWait"),28,y+71,304,11,medium,dim,.5);
    for (int group=0;group<3;group++) {
        CGFloat x=origins[group],w=widths[group];
        NSColor *color=tints[group];
        if (group>0) line(x-6,y+(sample?41:116),.5,sample?122:47,muted(dark));
        CGFloat gap=5, bw=MIN(29,floor((w-gap*(sizes[group]-1))/sizes[group]));
        CGFloat side=(w-sizes[group]*bw-(sizes[group]-1)*gap)/2;
        for (unsigned j=0;j<sizes[group];j++,core++) {
            if (!sample) continue;
            double pct=_cpu.corePercent[core];
            CGFloat left=x+side+j*(bw+gap);
            NSRect bg=NSMakeRect(left,y+41,bw,51);
            fill(bg,6,alpha(color,dark?.135:.115));
            if (isfinite(pct) && pct>0) {
                CGFloat h=MAX(1.5,MIN(51,51*pct/100.));
                NSRect r=NSMakeRect(left,y+92-h,bw,h);
                wash(r,MIN(5,h/2),alpha(color,1),alpha(color,.64),90);
            }
            label(isfinite(pct)?[NSString stringWithFormat:@"%.0f%%",pct]:@"—",
                  left-1,y+103,bw+2,10,medium,fg,.5);
        }
        ErhaiClusterInfo cluster=_info.clusters[2-group];
        label(names[group],x,y+125,w,10.5,medium,color,.5);
        label(cluster.freqValid?[ErhaiGHz(cluster.mhz) stringByAppendingString:@" GHz"]:@"—",
              x,y+142,w,12,strong,fg,.5);
        label(_info.cpuTempValid?ErhaiTemp(cluster.temp):@"—",x,y+160,w,10.5,nuRegular,dim,.5);
    }
}

static void meter(NSRect rect, NSString *title, NSString *caption, NSString *symbol,
                  double value, NSColor *tint, BOOL dark) {
    tile(rect,dark);
    CGFloat x=rect.origin.x,y=rect.origin.y;
    glyph(symbol,x+22,y+19,12,tint);
    label(title,x+35,y+19,112,12,medium,ink(dark),0);
    label(isfinite(value)?ErhaiPercent(value):@"—",x+14,y+45,87,22,strong,ink(dark),0);
    label(caption,x+14,y+70,96,10.5,nuRegular,sub(dark),0);
    NSPoint center=NSMakePoint(x+128,y+45);
    NSBezierPath *track=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x-18,center.y-18,36,36)];
    track.lineWidth=5; [alpha(tint,dark?.16:.13) setStroke]; [track stroke];
    if (isfinite(value) && value>0) {
        NSBezierPath *arc=[NSBezierPath bezierPath];
        [arc appendBezierPathWithArcWithCenter:center radius:18 startAngle:-90 endAngle:-90+MIN(100,value)*3.6 clockwise:NO];
        arc.lineCapStyle=NSLineCapStyleRound; arc.lineWidth=5; [tint setStroke]; [arc stroke];
    }
}

- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    BOOL dark=[[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua,NSAppearanceNameDarkAqua]] isEqual:NSAppearanceNameDarkAqua];
    NSColor *fg=ink(dark), *dim=sub(dark);
    wash(self.bounds,0,alpha(rgb(dark?0x0c1a26:0xd9ebf5),.94),alpha(rgb(dark?0x111326:0xe8e8f9),.93),65);
    [self drawHeader:dark];
    if (!NSIsEmptyRect(_power)) [self drawPower:dark];
    if (!NSIsEmptyRect(_processor)) {
        [self drawCPU:dark];
        CGFloat y=NSMaxY(_processor)+9;
        NSString *gpu=_info.gpuTempValid?[NSString stringWithFormat:@"Adreno 740 · %@",ErhaiTemp(_info.gpuTempC)]:@"Adreno 740";
        NSString *mem=_mem.valid?ErhaiRatio(ErhaiGiB(_mem.usedBytes),ErhaiGiB(_mem.totalBytes),@"GiB"):@"—";
        NSString *gpuTitle=_info.gpuLevel>0?[NSString stringWithFormat:@"GPU  ·  L%d",_info.gpuLevel]:@"GPU";
        meter(NSMakeRect(12,y,163,89),gpuTitle,gpu,@"square.3.layers.3d",
              _info.gpuBusyValid?_info.gpuBusy:NAN,iris(dark),dark);
        meter(NSMakeRect(184,y,164,89),L(@"live.ram"),mem,@"memorychip",
              _mem.valid?_mem.usedPercent:NAN,blue(dark),dark);
    }
    if (!NSIsEmptyRect(_network)) {
        tile(_network,dark);
        CGFloat y=_network.origin.y+24;
        glyph(@"network",35,y,13,dim);
        label(L(@"live.network"),49,y,58,12,medium,fg,0);
        for (int i=0;i<2;i++) {
            glyph(i?@"arrow.up":@"arrow.down",119+i*110,y,11,i?iris(dark):mint(dark));
            label(_net.valid?ErhaiRate(i?_net.txBytesPerSec:_net.rxBytesPerSec):@"—",130+i*110,y,92,12,strong,fg,0);
        }
    }
    CGFloat mid=_bottom+17;
    if (_info.displayValid && _info.displayRefreshHz>0) {
        glyph(@"display",33,mid,12,dim);
        label([NSString stringWithFormat:@"%@  %.0f Hz",L(@"live.display"),_info.displayRefreshHz],48,mid,142,11,medium,dim,0);
    }
    fill(NSMakeRect(229,_bottom+2,117,30),15,muted(dark));
    label(L(@"live.detail"),239,mid,80,12,medium,fg,.5);
    glyph(@"chevron.right",327,mid,10,fg);
}
@end
