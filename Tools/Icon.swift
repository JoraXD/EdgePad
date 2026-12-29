import AppKit

func draw(_ n: Int, path: String) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,
        samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let context = NSGraphicsContext(bitmapImageRep:bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let scale = CGFloat(n)/1024
    context.cgContext.scaleBy(x:scale,y:scale)
    func round(_ x:Double,_ y:Double,_ w:Double,_ h:Double,_ r:Double)->NSBezierPath {
        NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)
    }
    let base = round(88,88,848,848,191)
    NSGradient(starting:NSColor(white:0.065,alpha:1),ending:NSColor(white:0.22,alpha:1))!.draw(in:base,angle:80)
    NSColor(white:0.6,alpha:0.32).setStroke()
    base.lineWidth=7; base.stroke()
    let pad = round(187,258,650,508,78)
    NSColor(white:0.06,alpha:0.86).setFill(); pad.fill()
    NSColor(white:0.5,alpha:0.6).setStroke(); pad.lineWidth=12; pad.stroke()
    for (p,c) in [(round(236,307,70,410,35),0xffc257),(round(718,307,70,410,35),0x6bcfff),
                  (round(351,307,322,70,35),0x80ebbd)] {
        NSColor(srgbRed:CGFloat(c>>16)/255,green:CGFloat((c>>8)&255)/255,blue:CGFloat(c&255)/255,alpha:1).setFill()
        p.fill()
    }
    NSColor.white.setStroke()
    let line = NSBezierPath()
    line.lineWidth = 25
    line.appendRect(NSRect(x:459,y:510,width:106,height:106))
    for x in [423,601] { for y in [474,652] {
        let arc = NSBezierPath()
        let start = x==423 ? 0.0 : 180.0
        arc.appendArc(withCenter:NSPoint(x:x,y:y),radius:36,startAngle:start,
                      endAngle:start+((x==423)==(y==474) ? -270:270),clockwise:(x==423)==(y==474))
        line.append(arc)
        line.move(to:NSPoint(x:x==423 ? 459:565,y:y)); line.line(to:NSPoint(x:x==423 ? 459:565,y:y==474 ? 510:616))
        line.move(to:NSPoint(x:x,y:y==474 ? 510:616)); line.line(to:NSPoint(x:x==423 ? 459:565,y:y==474 ? 510:616))
    }}
    line.stroke()
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path))
}
for n in [16,32,128,256,512] {
    for s in 1...2 {
        try draw(n*s,path:CommandLine.arguments[1]+"/icon_\(n)x\(n)\(s == 2 ? "@2x" : "").png")
    }
}
func chunk(_ code: String,_ bytes: Data) -> Data {
    var header = Data(code.utf8)
    var length = UInt32(bytes.count+8).bigEndian
    header.append(Data(bytes:&length,count:4))
    return header + bytes
}
var icons = Data()
for (n, tags) in [(16,["icp4","ic11"]),(32,["icp5","ic12"]),(128,["ic07","ic13"]),(256,["ic08","ic14"]),(512,["ic09","ic10"])] {
    for s in 1...2 {
        let path = CommandLine.arguments[1]+"/icon_\(n)x\(n)\(s == 2 ? "@2x" : "").png"
        icons.append(chunk(tags[s-1],try Data(contentsOf:URL(fileURLWithPath:path))))
    }
}
try chunk("icns",icons).write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
