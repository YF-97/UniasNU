// SPDX-License-Identifier: BSD-2-Clause-Patent
#import "MenuBarRenderer.h"
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        ErhaiMenuBarRenderer *r = [ErhaiMenuBarRenderer new];
        ErhaiPrefs f = {.flags={YES,YES,YES,YES,YES,YES}};
        ErhaiCpuSample c = {.valid=YES,.totalPercent=17};
        ErhaiMemSample m = {.valid=YES,.usedPercent=55};
        ErhaiNetSample n = {.valid=YES,.txBytesPerSec=12000,.rxBytesPerSec=1700000};
        ErhaiPowerSample p = {.valid=YES,.online=YES,.inputKnown=YES,.inputW=7.1,.percentValid=YES,.percent=99};
        for(int i=0;i<4;i++) {
            n.proxyEnabled=i<2;
            r.gpuBusy=i ? 88 : 46;
            f.flags[ErhaiFlagBarGPU]=i!=3;
            f.flags[ErhaiFlagTintValues]=i==2;
            f.flags[ErhaiFlagBarBolt]=i!=3;
            p.percent=(int[]){50,100,10,75}[i];
            p.online=i!=1;
            p.loadW=6.2;
            CGFloat w=0;
            NSAppearance *a=[NSAppearance appearanceNamed:i ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
            CGImageRef im=[r createBarCGImageForPrefs:f cpu:c memory:m network:n power:p appearance:a scale:2 outWidth:&w];
            assert(w==(i==3 ? 118 : 148));
            assert(im && CGImageGetWidth(im)==w*2);
            printf("width %.0f pt\n",w);
            CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
            CGContextRef bg=CGBitmapContextCreate(NULL,w*2,44,8,0,cs,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
            CGRect rect=CGRectMake(0,0,w*2,44);
            CGContextSetGrayFillColor(bg,i?.12:.96,1);
            CGContextFillRect(bg,rect);
            CGContextDrawImage(bg,rect,im);
            CGImageRef preview=CGBitmapContextCreateImage(bg);
            NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithCGImage:preview];
            CGImageRelease(preview);
            CGContextRelease(bg);
            CGColorSpaceRelease(cs);
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
               writeToFile:[NSString stringWithFormat:@"build/bar%d.png",i] atomically:YES];
            CGImageRelease(im);
            c.totalPercent=100; m.usedPercent=80; p.charging=YES; p.inputW=119.8; p.percent=100;
            n.txBytesPerSec=104857500; n.rxBytesPerSec=999000;
        }
#ifndef OLD
        NSString *(^sig)(ErhaiPowerSample) = ^(ErhaiPowerSample s){
            return [r signatureForPrefs:f cpu:c memory:m network:n power:s];
        };
        NSString *last=sig(p);
        p.online=NO;
        assert(![last isEqual:sig(p)]);
        last=sig(p); p.percent--;
        assert(![last isEqual:sig(p)]);
        f.flags[ErhaiFlagBarFPS]=YES;
        r.fps=-1;
        NSString *fpsSig=[r signatureForPrefs:f cpu:c memory:m network:n power:p];
        r.fps=0;
        assert(![fpsSig isEqual:[r signatureForPrefs:f cpu:c memory:m network:n power:p]]);
        fpsSig=[r signatureForPrefs:f cpu:c memory:m network:n power:p];
        r.fps=82;
        assert(![fpsSig isEqual:[r signatureForPrefs:f cpu:c memory:m network:n power:p]]);
        CGFloat fpsW=0;
        CGImageRef fpsIm=[r createBarCGImageForPrefs:f cpu:c memory:m network:n power:p
                                          appearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
                                               scale:2 outWidth:&fpsW];
        assert(fpsIm && fpsW==148 && CGImageGetWidth(fpsIm)==fpsW*2);
        CGImageRelease(fpsIm);
        // GPU and FPS together: all six columns. Then the FPS column alone.
        f.flags[ErhaiFlagBarGPU]=YES;
        p.online=YES;
        CGFloat sixW=0;
        CGImageRef sixIm=[r createBarCGImageForPrefs:f cpu:c memory:m network:n power:p
                                          appearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
                                               scale:2 outWidth:&sixW];
        assert(sixIm && sixW==178 && CGImageGetWidth(sixIm)==sixW*2);
        CGImageRelease(sixIm);
        ErhaiPrefs fpsOnly={.flags[ErhaiFlagBarFPS]=YES};
        CGFloat onlyW=0;
        CGImageRef onlyIm=[r createBarCGImageForPrefs:fpsOnly cpu:c memory:m network:n power:p
                                             appearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
                                                  scale:2 outWidth:&onlyW];
        assert(onlyIm && onlyW==30 && CGImageGetWidth(onlyIm)==onlyW*2);
        CGImageRelease(onlyIm);
        r.fps=-1;
        CGImageRef noneIm=[r createBarCGImageForPrefs:fpsOnly cpu:c memory:m network:n power:p
                                             appearance:[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
                                                  scale:2 outWidth:&onlyW];
        assert(noneIm && onlyW==30);
        CGImageRelease(noneIm);
#endif
    }
}
