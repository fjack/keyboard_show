import AppKit
import Foundation

// A miniature of the three raised signal keys, drawn at each macOS icon size.
func rgba(_ v:UInt32,alpha:CGFloat = 1) -> NSColor {
    NSColor(srgbRed:CGFloat(v>>16 & 255)/255,green:CGFloat(v>>8 & 255)/255,blue:CGFloat(v & 255)/255,alpha:alpha)
}
func rounded(_ rect:NSRect,_ radius:CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
}
func render(_ px:Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:px,pixelsHigh:px,bitsPerSample:8,samplesPerPixel:4,
                                 hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let ctx = NSGraphicsContext(bitmapImageRep:bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.cgContext.scaleBy(x:CGFloat(px)/1024,y:CGFloat(px)/1024)
    let base = rounded(NSRect(x:83,y:84,width:858,height:858),202)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = rgba(0x081323,alpha:0.35)
    shadow.shadowBlurRadius = CGFloat(px)*0.026
    shadow.shadowOffset = NSSize(width:0,height:-18)
    shadow.set()
    rgba(0x141F31).setFill()
    base.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting:rgba(0x121C2B),ending:rgba(0x35455C))!.draw(in:base,angle:90)
    rgba(0xFFFFFF,alpha:0.28).setStroke()
    base.lineWidth = 5
    base.stroke()
    let bed = rounded(NSRect(x:148,y:287,width:728,height:447),104)
    rgba(0x0A1322).setFill(); bed.fill()
    rgba(0x526981).setStroke(); bed.lineWidth = 5; bed.stroke()
    let colors:[(UInt32,UInt32)] = [(0xFF9C25,0xFFCB6A),(0x955AFA,0xD1B5FF),(0x1BCE81,0x72F7BC)]
    for i in 0..<3 {
        let x = CGFloat(183+i*226)
        let pair = colors[i]
        let foot = rounded(NSRect(x:x,y:326,width:206,height:372),62)
        let face = rounded(NSRect(x:x+3,y:376,width:200,height:321),59)
        rgba(pair.0,alpha:0.56).setFill(); foot.fill()
        NSGradient(starting:rgba(pair.0),ending:rgba(pair.1))!.draw(in:face,angle:90)
        rgba(0xFFFFFF,alpha:0.47).setStroke(); face.lineWidth = 4; face.stroke()
        if px >= 32 {
            rgba(0x1B2031,alpha:0.76).setFill()
            rounded(NSRect(x:x+63,y:522,width:80,height:27),13.5).fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using:.png,properties:[:])!
}
let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try render(size*scale).write(to:folder.appendingPathComponent(name))
    }
}
