#!/usr/bin/env swift
// Run from the repository root with `xcrun swift scripts/make-icon.swift`.
import AppKit

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let folder = root.appendingPathComponent(".build/icon/AppIcon.iconset")
let output = root.appendingPathComponent("scripts/AppIcon.icns")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius)
}

func shade(_ path: NSBezierPath, _ top: UInt32, _ bottom: UInt32) {
    NSGradient(starting: color(top), ending: color(bottom))!.draw(in: path, angle: -90)
}

func outline(_ path: NSBezierPath, _ ink: NSColor, _ width: CGFloat) {
    ink.setStroke()
    path.lineWidth = width
    path.lineJoinStyle = .round
    path.stroke()
}

func tile() -> NSBezierPath {
    // Smoothly enter the corners from the straight edges.
    let path = NSBezierPath()
    for quadrant in 0..<4 {
        var rotation = AffineTransform(translationByX: 512, byY: 512)
        rotation.rotate(byDegrees: CGFloat(quadrant) * 90)
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            rotation.transform(NSPoint(x: x, y: y))
        }
        if quadrant == 0 { path.move(to: point(150, -412)) }
        path.curve(to: point(412, -150), controlPoint1: point(350, -412), controlPoint2: point(412, -350))
        path.line(to: point(412, 150))
    }
    path.close()
    return path
}

func paint(_ edge: Int) {
    let tiny = edge <= 32
    let base = tile()
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowOffset = NSSize(width: 0, height: -15)
    shadow.shadowBlurRadius = CGFloat(edge) * 0.023
    shadow.shadowColor = color(0x000000, alpha: 0.38)
    shadow.set()
    color(0x151619).setFill()
    base.fill()
    NSGraphicsContext.restoreGraphicsState()
    shade(base, 0x36393F, 0x0C0D10)
    if !tiny {
        outline(base, color(0x000000, alpha: 0.50), 3)
        NSGraphicsContext.saveGraphicsState()
        base.addClip()
        outline(base, color(0xFFFFFF, alpha: 0.18), 9)
        NSGraphicsContext.restoreGraphicsState()
    }

    // At small sizes, make the case and charge cells survive pixel rounding.
    let body = rounded(202, 336, 570, 352, 71)
    let ink = color(0x16171B)
    let ivory = color(0xFFF6E7)
    let terminal = rounded(798, 448, tiny ? 52 : 42, 128, 19)
    shade(terminal, 0xFFF6E7, 0xDACFBC)
    ink.setFill()
    body.fill()
    outline(body, ivory, tiny ? 48 : 34)
    if tiny {
        shade(rounded(249, 392, 171, 240, 24), 0xFFF9EE, 0xF5E9D1)
        shade(rounded(565, 392, 157, 240, 24), 0x9298A2, 0x646A75)
    } else {
        for index in 0..<4 {
            let cell = rounded(246 + CGFloat(index) * 125, 382, 107, 260, 22)
            if index < 2 { shade(cell, 0xFFFBF2, 0xEADFC9) }
            else { shade(cell, 0x747A84, 0x414750) }
            outline(cell, color(0xFFFFFF, alpha: 0.15), 2)
        }
    }

    let bolt = NSBezierPath()
    bolt.move(to: NSPoint(x: 591, y: 792))
    bolt.line(to: NSPoint(x: 333, y: 466))
    bolt.line(to: NSPoint(x: 474, y: 466))
    bolt.line(to: NSPoint(x: 405, y: 232))
    bolt.line(to: NSPoint(x: 663, y: 558))
    bolt.line(to: NSPoint(x: 522, y: 558))
    bolt.close()
    outline(bolt, ink, tiny ? 80 : 56)
    outline(bolt, color(0xFF715B), tiny ? 22 : 14)
    shade(bolt, 0xFF9B80, 0xFF533E)
}

func png(edge: Int) throws -> Data {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: edge, pixelsHigh: edge,
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CocoaError(.fileWriteUnknown) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    defer { NSGraphicsContext.restoreGraphicsState() }
    let scale = CGFloat(edge) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    paint(edge)
    guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    return data
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        let url = folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try png(edge: size * scale).write(to: url, options: .atomic)
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", folder.path, "-o", output.path]
try tool.run()
tool.waitUntilExit()
guard tool.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
