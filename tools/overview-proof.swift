// SPDX-License-Identifier: BSD-2-Clause-Patent
// AppKit contact sheet of the actual views rendered by tests/overview.sh.
import AppKit
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let size = NSSize(width: 832,height: 767)
let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1664,pixelsHigh:1534,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
rep.size=size
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
NSGradient(colors:[NSColor(srgbRed:0.83,green:0.91,blue:0.94,alpha:1),NSColor(srgbRed:0.89,green:0.90,blue:0.96,alpha:1),NSColor(srgbRed:0.79,green:0.84,blue:0.94,alpha:1)])!.draw(in:NSRect(origin:.zero,size:size),angle:-32)
func label(_ s:String, _ x:CGFloat, _ y:CGFloat, _ pt:CGFloat, _ weight:NSFont.Weight, _ opacity:CGFloat){
    let style:[NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:pt,weight:weight),.foregroundColor:NSColor(srgbRed:0.05,green:0.11,blue:0.22,alpha:opacity)]
    (s as NSString).draw(at:NSPoint(x:x,y:y),withAttributes:style)
}
label("Unias NU",42,709,27,.bold,1)
label("v0.2.0    /    小米平板 6S Pro",186,714,14,.medium,0.72)
label("界面预览   ·   示例数据",650,714,13,.medium,0.78)
for (i,name) in ["dark","light"].enumerated(){
    let pic=NSImage(contentsOf:input.appendingPathComponent(name+".png"))!
    let h=CGFloat(pic.representations[0].pixelsHigh)/2
    pic.draw(in:NSRect(x:CGFloat(i*388)+18,y:718-h,width:408,height:h),from:.zero,operation:.sourceOver,fraction:1)
}
NSGraphicsContext.restoreGraphicsState()
try rep.representation(using:.png,properties:[:])!.write(to:output)
