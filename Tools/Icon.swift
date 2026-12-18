// Render the same vector design at every native macOS icon size.
import AppKit

let directory = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
func rgb(_ hex:Int) -> NSColor {
    NSColor(srgbRed:CGFloat(hex >> 16)/255,green:CGFloat((hex >> 8) & 255)/255,blue:CGFloat(hex & 255)/255,alpha:1)
}
func shadow(_ blur:CGFloat, _ y:CGFloat, _ opacity:CGFloat) {
    let s = NSShadow()
    s.shadowBlurRadius = blur
    s.shadowOffset = .init(width:0,height:y)
    s.shadowColor = rgb(0x002927).withAlphaComponent(opacity)
    s.set()
}
func paint(_ size:Int) throws -> Data {
    let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let scale = CGFloat(size)/1024
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let ctx = NSGraphicsContext(bitmapImageRep:image)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.scaleBy(x:scale,y:scale)
    let tile = NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:186,yRadius:186)
    cg.saveGState()
    shadow(24*scale,-14*scale,0.30)
    rgb(0x06564e).setFill()
    tile.fill()
    cg.restoreGState()
    NSGradient(colors:[rgb(0x20bc9e),rgb(0x08776c),rgb(0x05404a)])!.draw(in:tile,angle:-64)
    NSColor.white.withAlphaComponent(0.24).setStroke()
    tile.lineWidth = 4
    tile.stroke()

    // A speech bubble that transitions from a waveform to two lines of type.
    let bubble = NSBezierPath()
    bubble.move(to:.init(x:342,y:748))
    bubble.line(to:.init(x:682,y:748))
    bubble.curve(to:.init(x:805,y:625),controlPoint1:.init(x:766,y:748),controlPoint2:.init(x:805,y:709))
    bubble.line(to:.init(x:805,y:460))
    bubble.curve(to:.init(x:682,y:337),controlPoint1:.init(x:805,y:376),controlPoint2:.init(x:766,y:337))
    bubble.line(to:.init(x:497,y:337))
    bubble.line(to:.init(x:374,y:242))
    bubble.curve(to:.init(x:342,y:258),controlPoint1:.init(x:360,y:231),controlPoint2:.init(x:342,y:238))
    bubble.line(to:.init(x:342,y:337))
    bubble.curve(to:.init(x:219,y:460),controlPoint1:.init(x:258,y:337),controlPoint2:.init(x:219,y:376))
    bubble.line(to:.init(x:219,y:625))
    bubble.curve(to:.init(x:342,y:748),controlPoint1:.init(x:219,y:709),controlPoint2:.init(x:258,y:748))
    bubble.close()
    cg.saveGState()
    shadow(19*scale,-13*scale,0.32)
    rgb(0xa5f6dd).setFill()
    bubble.fill()
    cg.restoreGState()
    NSGradient(colors:[rgb(0xc4fff1),rgb(0xffffff)])!.draw(in:bubble,angle:77)
    rgb(0x07655e).setFill()
    for (i,h) in [98,224,156].enumerated() {
        let bar = NSRect(x:293+CGFloat(82*i),y:543-CGFloat(h)/2,width:53,height:CGFloat(h))
        NSBezierPath(roundedRect:bar,xRadius:26,yRadius:26).fill()
    }
    for i in 0...1 {
        NSBezierPath(roundedRect:NSRect(x:546,y:CGFloat(465+102*i),width:i == 0 ? 126 : 184,height:53),xRadius:26,yRadius:26).fill()
    }
    return image.representation(using:.png,properties:[:])!
}
for width in [16,32,128,256,512] {
    for factor in [1,2] {
        let name = "icon_\(width)x\(width)" + (factor == 1 ? "" : "@2x") + ".png"
        try paint(width*factor).write(to:directory.appending(path:name))
    }
}
