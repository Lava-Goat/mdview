// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright © 2026 Lava Goat Software
import AppKit
import Foundation
let destination = CommandLine.arguments[1]
let manager = FileManager.default
try manager.createDirectory(atPath: destination, withIntermediateDirectories: true)

// The artwork follows Apple's macOS icon grid: a 1024-point canvas with the icon
// shape occupying the central 824 points. The system draws the shadow, so none is baked in.
let canvas: CGFloat = 1024
let iconRect = NSRect(x: 100, y: 100, width: 824, height: 824)

/// Apple's icon shape has continuous corners that flow into the sides. A superellipse
/// with exponent 5 matches it to within a pixel at this size.
func squircle(_ rect: NSRect, exponent n: CGFloat = 5) -> NSBezierPath {
    let path = NSBezierPath()
    let a = rect.width / 2, b = rect.height / 2, cx = rect.midX, cy = rect.midY
    let steps = 1440
    for i in 0..<steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let y = cy + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        if i == 0 { path.move(to: NSPoint(x: x, y: y)) } else { path.line(to: NSPoint(x: x, y: y)) }
    }
    path.close()
    return path
}
func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(calibratedRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

func circle(_ center: NSPoint, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
}
func serif(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let system = NSFont.systemFont(ofSize: size, weight: weight)
    return system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? system
}

// The idea: a page of raw Markdown source, and a loupe through which the same
// passage appears as beautifully set type. Source outside, typography inside.
func drawIcon() {
    let shape = squircle(iconRect)
    NSGradient(starting: color(0xEBE7DE), ending: color(0xFBF9F4))!.draw(in: shape, angle: 90)

    // Single-spaced monospaced Markdown fills the page.
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    let mono = NSFont.monospacedSystemFont(ofSize: 36, weight: .regular)
    let sourceAttributes: [NSAttributedString.Key: Any] = [.font: mono, .foregroundColor: color(0x8F8B83)]
    let source = ["# A little room to think.", "", "Your words deserve a little", "**breathing room**. Open a", "Markdown file and settle into", "a thoughtful *reading view*,", "with crisp headings, generous", "spacing, and typography that", "feels at home on a Mac.", "", "> Simplicity is making room", "> for what matters.", "", "- [x] Read beautifully", "- [x] Light or dark", "- [ ] Your next great idea", "", "| Action | Shortcut |", "| :--- | :--- |", "| Open a document | ⌘O |"]
    var y = iconRect.maxY - 70 - 44
    for line in source {
        (line as NSString).draw(at: NSPoint(x: iconRect.minX + 60, y: y), withAttributes: sourceAttributes)
        y -= 44
    }
    NSGraphicsContext.restoreGraphicsState()

    // Loupe geometry: ring, glass, and a handle toward the lower right, all inside the icon shape.
    let center = NSPoint(x: 566, y: 476)
    let outerRadius: CGFloat = 234, innerRadius: CGFloat = 196
    let ring = circle(center, outerRadius); ring.append(circle(center, innerRadius)); ring.windingRule = .evenOdd
    let angle: CGFloat = -45 * .pi / 180
    let handleLength: CGFloat = 164, handleWidth: CGFloat = 94
    let handleStart = NSPoint(x: center.x + cos(angle) * (outerRadius - 22), y: center.y + sin(angle) * (outerRadius - 22))
    let handleTransform = NSAffineTransform()
    handleTransform.translateX(by: handleStart.x, yBy: handleStart.y)
    handleTransform.rotate(byRadians: angle)
    let handle = NSBezierPath(roundedRect: NSRect(x: 0, y: -handleWidth / 2, width: handleLength + 22, height: handleWidth), xRadius: handleWidth / 2, yRadius: handleWidth / 2)
    handle.transform(using: handleTransform as AffineTransform)

    // Shadow of the whole loupe.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.34)
    shadow.shadowBlurRadius = 42
    shadow.shadowOffset = NSSize(width: 0, height: -24)
    shadow.set()
    let loupe = NSBezierPath(); loupe.append(circle(center, outerRadius)); loupe.append(handle)
    color(0x202329).setFill(); loupe.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Through the glass: a brighter page and set type.
    NSGraphicsContext.saveGraphicsState()
    let glass = circle(center, innerRadius)
    glass.addClip()
    NSGradient(starting: color(0xFFFFFF), ending: color(0xFDFCFA))!.draw(in: glass, angle: 90)
    let ink = color(0x22252D)
    let heading: [NSAttributedString.Key: Any] = [.font: serif(50, .bold), .foregroundColor: ink]
    let body: [NSAttributedString.Key: Any] = [.font: serif(31, .regular), .foregroundColor: ink]
    let bodyItalic: [NSAttributedString.Key: Any] = [.font: NSFontManager.shared.convert(serif(31, .regular), toHaveTrait: .italicFontMask), .foregroundColor: ink]
    let left = center.x - 156
    var line = center.y + 112
    ("A little room" as NSString).draw(at: NSPoint(x: left, y: line), withAttributes: heading); line -= 58
    ("to think." as NSString).draw(at: NSPoint(x: left, y: line), withAttributes: heading); line -= 62
    for text in ["Your words deserve a little", "breathing room. Open a file", "and settle into a thoughtful", "reading view, with crisp", "headings, generous spacing,", "and typography that feels"] {
        (text as NSString).draw(at: NSPoint(x: left, y: line), withAttributes: body); line -= 43
    }
    ("right at home." as NSString).draw(at: NSPoint(x: left, y: line), withAttributes: bodyItalic)
    // Glass: a soft highlight from the upper left and a shaded edge against the ring.
    NSGradient(colorsAndLocations: (color(0xFFFFFF, alpha: 0.5), 0), (color(0xFFFFFF, alpha: 0), 1))!.draw(in: glass, relativeCenterPosition: NSPoint(x: -0.45, y: 0.5))
    NSGradient(colorsAndLocations: (color(0x000000, alpha: 0), 0), (color(0x000000, alpha: 0), 0.84), (color(0x000000, alpha: 0.24), 1))!.draw(in: glass, relativeCenterPosition: .zero)
    NSGraphicsContext.restoreGraphicsState()

    // Graphite ring with a steel inner lip, then the handle.
    NSGradient(starting: color(0x1D2026), ending: color(0x4D525B))!.draw(in: ring, angle: 90)
    let lip = circle(center, innerRadius + 3); lip.lineWidth = 5; color(0xC3C8D0).setStroke(); lip.stroke()
    let edge = circle(center, outerRadius - 1.5); edge.lineWidth = 2; color(0xFFFFFF, alpha: 0.22).setStroke(); edge.stroke()
    NSGradient(starting: color(0x15171C), ending: color(0x3A3E46))!.draw(in: handle, angle: 45)
    NSGraphicsContext.saveGraphicsState()
    handle.addClip()
    let sheen = NSBezierPath(); sheen.lineWidth = 6; color(0xFFFFFF, alpha: 0.16).setStroke()
    let sheenTransform = NSAffineTransform(); sheenTransform.translateX(by: handleStart.x, yBy: handleStart.y); sheenTransform.rotate(byRadians: angle)
    sheen.move(to: NSPoint(x: 30, y: handleWidth / 2 - 10)); sheen.line(to: NSPoint(x: handleLength, y: handleWidth / 2 - 10))
    sheen.transform(using: sheenTransform as AffineTransform); sheen.stroke()
    NSGraphicsContext.restoreGraphicsState()
}

var images: [[String: String]] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        let transform = NSAffineTransform(); transform.scale(by: CGFloat(pixels) / canvas); transform.concat()
        drawIcon()
        NSGraphicsContext.restoreGraphicsState()
        let file = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: destination).appendingPathComponent(file))
        images.append(["size": "\(size)x\(size)", "idiom": "mac", "filename": file, "scale": "\(scale)x"])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: destination).appendingPathComponent("Contents.json"))
