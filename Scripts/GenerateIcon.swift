import AppKit
import Foundation
let destination = CommandLine.arguments[1]
let manager = FileManager.default
try manager.createDirectory(atPath: destination, withIntermediateDirectories: true)
func rounded(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius) }
func drawIcon() {
    let outer = rounded(NSRect(x: 70,y: 70,width: 884,height: 884),192)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.2); shadow.shadowBlurRadius = 25; shadow.shadowOffset = NSSize(width:0,height:-12); shadow.set()
    NSColor(calibratedRed:0.19,green:0.42,blue:0.44,alpha:1).setFill(); outer.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting:NSColor(calibratedRed:0.68,green:0.86,blue:0.84,alpha:1),ending:NSColor(calibratedRed:0.24,green:0.55,blue:0.57,alpha:1))!.draw(in:outer,angle:-90)
    NSColor.white.withAlphaComponent(0.25).setStroke(); outer.lineWidth = 2; outer.stroke()
    let page = NSBezierPath(); page.move(to:NSPoint(x:279,y:818)); page.line(to:NSPoint(x:632,y:818)); page.line(to:NSPoint(x:768,y:682)); page.line(to:NSPoint(x:768,y:230)); page.curve(to:NSPoint(x:734,y:196),controlPoint1:NSPoint(x:768,y:211),controlPoint2:NSPoint(x:753,y:196)); page.line(to:NSPoint(x:279,y:196)); page.curve(to:NSPoint(x:245,y:230),controlPoint1:NSPoint(x:260,y:196),controlPoint2:NSPoint(x:245,y:211)); page.line(to:NSPoint(x:245,y:784)); page.curve(to:NSPoint(x:279,y:818),controlPoint1:NSPoint(x:245,y:803),controlPoint2:NSPoint(x:260,y:818)); page.close()
    NSGraphicsContext.saveGraphicsState()
    let ps = NSShadow(); ps.shadowColor = NSColor(calibratedWhite:0,alpha:0.25); ps.shadowBlurRadius = 25; ps.shadowOffset = NSSize(width:0,height:-12); ps.set(); NSColor.white.setFill(); page.fill(); NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting:NSColor.white,ending:NSColor(calibratedWhite:0.94,alpha:1))!.draw(in:page,angle:-90)
    let fold = NSBezierPath(); fold.move(to:NSPoint(x:632,y:818)); fold.line(to:NSPoint(x:632,y:716)); fold.curve(to:NSPoint(x:666,y:682),controlPoint1:NSPoint(x:632,y:697),controlPoint2:NSPoint(x:647,y:682)); fold.line(to:NSPoint(x:768,y:682)); fold.close(); NSColor(calibratedRed:0.80,green:0.89,blue:0.89,alpha:1).setFill(); fold.fill()
    let serif = NSFont.systemFont(ofSize:240,weight:.semibold).fontDescriptor.withDesign(.serif)!
    let attrs:[NSAttributedString.Key:Any] = [.font:NSFont(descriptor:serif,size:240)!, .foregroundColor:NSColor(calibratedRed:0.12,green:0.29,blue:0.32,alpha:1)]
    ("M" as NSString).draw(at:NSPoint(x:303,y:405),withAttributes:attrs)
    let down = NSBezierPath(); down.move(to:NSPoint(x:658,y:583)); down.line(to:NSPoint(x:658,y:449)); down.move(to:NSPoint(x:617,y:490)); down.line(to:NSPoint(x:658,y:449)); down.line(to:NSPoint(x:699,y:490)); down.lineWidth = 22; down.lineCapStyle = .round; down.lineJoinStyle = .round; NSColor(calibratedRed:0.24,green:0.55,blue:0.57,alpha:1).setStroke(); down.stroke()
    NSColor(calibratedRed:0.66,green:0.74,blue:0.75,alpha:1).setFill()
    rounded(NSRect(x:321,y:342,width:371,height:15),7.5).fill()
    rounded(NSRect(x:321,y:292,width:275,height:15),7.5).fill()
}
var images:[[String:String]] = []
for size in [16,32,128,256,512] {
 for scale in [1,2] {
    let pixels = size * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    rep.size = NSSize(width:pixels,height:pixels)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
    let transform = NSAffineTransform(); transform.scale(by:CGFloat(pixels)/1024); transform.concat(); drawIcon(); NSGraphicsContext.restoreGraphicsState()
    let file = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:destination).appendingPathComponent(file))
    images.append(["size":"\(size)x\(size)","idiom":"mac","filename":file,"scale":"\(scale)x"])
 }
}
let contents:[String:Any] = ["images":images,"info":["author":"xcode","version":1]]
try JSONSerialization.data(withJSONObject:contents,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:destination).appendingPathComponent("Contents.json"))
