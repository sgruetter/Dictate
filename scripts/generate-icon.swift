#!/usr/bin/env swift
import AppKit

func renderIcon(pixels: Int) -> Data? {
    let size = NSSize(width: pixels, height: pixels)
    guard
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
    else {
        return nil
    }
    rep.size = size

    NSGraphicsContext.saveGraphicsState()
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
        NSGraphicsContext.restoreGraphicsState()
        return nil
    }
    NSGraphicsContext.current = context

    let s = CGFloat(pixels)
    let inset = s * 0.08
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = rect.width * 0.225
    let roundedPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.10, green: 0.13, blue: 0.22, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.18, green: 0.26, blue: 0.44, alpha: 1.0)
    )
    gradient?.draw(in: roundedPath, angle: 90)

    NSColor(calibratedWhite: 1.0, alpha: 0.14).setStroke()
    roundedPath.lineWidth = max(1, s * 0.015)
    roundedPath.stroke()

    let micColor = NSColor(calibratedRed: 0.96, green: 0.97, blue: 1.0, alpha: 1.0)
    micColor.setFill()
    micColor.setStroke()

    let capsuleW = s * 0.22
    let capsuleH = s * 0.36
    let capsuleRect = NSRect(
        x: (s - capsuleW) / 2,
        y: s * 0.43,
        width: capsuleW,
        height: capsuleH
    )
    NSBezierPath(roundedRect: capsuleRect, xRadius: capsuleW / 2, yRadius: capsuleW / 2).fill()

    let arcPath = NSBezierPath()
    let arcRadius = s * 0.20
    let arcCenter = NSPoint(x: s / 2, y: s * 0.54)
    arcPath.appendArc(
        withCenter: arcCenter,
        radius: arcRadius,
        startAngle: 180,
        endAngle: 360,
        clockwise: false
    )
    arcPath.lineWidth = max(2, s * 0.048)
    arcPath.lineCapStyle = .round
    arcPath.stroke()

    let stemPath = NSBezierPath()
    stemPath.move(to: NSPoint(x: s / 2, y: s * 0.34))
    stemPath.line(to: NSPoint(x: s / 2, y: s * 0.23))
    stemPath.move(to: NSPoint(x: s * 0.38, y: s * 0.23))
    stemPath.line(to: NSPoint(x: s * 0.62, y: s * 0.23))
    stemPath.lineWidth = max(2, s * 0.048)
    stemPath.lineCapStyle = .round
    stemPath.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

func run() throws -> Int32 {
    guard CommandLine.arguments.count == 2 else {
        fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
        return 1
    }

    let outputPath = CommandLine.arguments[1]
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("dictate-icon-\(UUID().uuidString).iconset", isDirectory: true)

    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let entries: [(String, Int)] = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]

    for (name, pixels) in entries {
        guard let data = renderIcon(pixels: pixels) else {
            fputs("Failed to render \(name)\n", stderr)
            return 1
        }
        try data.write(to: tempDir.appendingPathComponent(name))
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", tempDir.path, "-o", outputPath]
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
}

do {
    exit(try run())
} catch {
    fputs("Icon generation failed: \(error)\n", stderr)
    exit(1)
}
