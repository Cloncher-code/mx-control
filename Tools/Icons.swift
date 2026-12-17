import AppKit

func draw(_ n:Int, menu:Bool, file:String) {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let ctx = NSGraphicsContext(bitmapImageRep:bitmap)!
    NSGraphicsContext.current = ctx
    let g = ctx.cgContext
    g.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
    func ink(_ r:CGFloat,_ b:CGFloat,_ c:CGFloat)->NSColor { NSColor(srgbRed:r,green:b,blue:c,alpha:1) }
    func pill(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat)->NSBezierPath {
        NSBezierPath(roundedRect:NSRect(x:x,y:y,width:w,height:h),xRadius:r,yRadius:r)
    }
    if !menu {
        let tile = pill(84,84,856,856,200)
        NSGradient(starting:ink(0.04,0.19,0.24),ending:ink(0.04,0.68,0.63))!.draw(in:tile,angle:58)
        NSColor.white.withAlphaComponent(0.23).setStroke()
        tile.lineWidth = 6; tile.stroke()
    }
    g.translateBy(x:512,y:512)
    if !menu { g.rotate(by:-0.28) } else { g.scaleBy(x:1.55,y:1.55) }
    g.translateBy(x:-512,y:-512)
    let shell = NSBezierPath()
    shell.move(to:NSPoint(x:492,y:816))
    shell.curve(to:NSPoint(x:751,y:566),controlPoint1:NSPoint(x:650,y:816),controlPoint2:NSPoint(x:749,y:737))
    shell.curve(to:NSPoint(x:509,y:201),controlPoint1:NSPoint(x:762,y:345),controlPoint2:NSPoint(x:701,y:201))
    shell.curve(to:NSPoint(x:211,y:374),controlPoint1:NSPoint(x:377,y:201),controlPoint2:NSPoint(x:239,y:273))
    shell.curve(to:NSPoint(x:304,y:602),controlPoint1:NSPoint(x:187,y:446),controlPoint2:NSPoint(x:303,y:469))
    shell.curve(to:NSPoint(x:492,y:816),controlPoint1:NSPoint(x:305,y:749),controlPoint2:NSPoint(x:370,y:812))
    shell.close()
    if menu { NSColor.black.setFill(); shell.fill() }
    else {
        g.saveGState(); g.setShadow(offset:CGSize(width:0,height:-22),blur:36,color:NSColor.black.withAlphaComponent(0.32).cgColor)
        NSColor.white.setFill(); shell.fill();g.restoreGState()
        NSGradient(starting:ink(0.73,0.87,0.88),ending:.white)!.draw(in:shell,angle:65)
    }
    if menu { g.setBlendMode(.clear) }
    ink(0.04,0.27,0.31).setFill()
    pill(480,557,menu ? 88 : 72,174,36).fill()
    if !menu {
        ink(0.15,0.93,0.8).setFill()
        pill(495,581,42,126,21).fill()
    }
    ink(0.03,0.45,0.47).setStroke()
    let arc = NSBezierPath()
    arc.move(to:NSPoint(x:239,y:343))
    arc.curve(to:NSPoint(x:408,y:514),controlPoint1:NSPoint(x:342,y:383),controlPoint2:NSPoint(x:395,y:415))
    arc.lineCapStyle = .round;arc.lineWidth = menu ? 52 : 27;arc.stroke()
    NSGraphicsContext.current = nil
    try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:file))
}
for size in [16,32,128,256,512] {
    for factor in [1,2] {
        let name = "Assets/MX.iconset/icon_\(size)x\(size)" + (factor == 1 ? "" : "@2x") + ".png"
        draw(size*factor,menu:false,file:name)
    }
}
draw(72,menu:true,file:"Assets/MenuTemplate.png")
