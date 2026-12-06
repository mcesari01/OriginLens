#!/usr/bin/env swift
// Renders the OriginLens app icon (a lens over layered storage blocks) into AppIcon.appiconset.
// Usage: swift scripts/generate-app-icon.swift [output-appiconset-directory]
import AppKit
import CoreGraphics

let output = CommandLine.arguments.count > 1
    ? URL(fileURLWithPath: CommandLine.arguments[1])
    : URL(fileURLWithPath: "App/OriginLens/Assets.xcassets/AppIcon.appiconset")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
    )
}

func render(size: Int) -> Data {
    let scale = CGFloat(size) / 1024
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: scale, y: scale)

    // macOS icon grid: 824 pt body, 100 pt margin, continuous corners.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
    context.addPath(bodyPath)
    context.setFillColor(color(0x1B2340))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(bodyPath)
    context.clip()
    let background = CGGradient(colorsSpace: space, colors: [color(0x283A6E), color(0x14203F), color(0x0E3B4A)] as CFArray, locations: [0, 0.55, 1])!
    context.drawLinearGradient(background, start: CGPoint(x: 150, y: 924), end: CGPoint(x: 874, y: 100), options: [])

    // Layered storage blocks.
    let blocks: [(CGRect, UInt32)] = [
        (CGRect(x: 170, y: 520, width: 380, height: 330), 0x3FB6C9),
        (CGRect(x: 566, y: 640, width: 288, height: 210), 0x8C7BEA),
        (CGRect(x: 566, y: 520, width: 138, height: 104), 0xF2A65A),
        (CGRect(x: 716, y: 520, width: 138, height: 104), 0xE2708F),
        (CGRect(x: 170, y: 170, width: 250, height: 334), 0x5B8DEF),
        (CGRect(x: 436, y: 330, width: 418, height: 174), 0x49C49A),
        (CGRect(x: 436, y: 170, width: 200, height: 144), 0x9AA6BF),
        (CGRect(x: 652, y: 170, width: 202, height: 144), 0x6E7FA3),
    ]
    for (rect, hex) in blocks {
        let path = CGPath(roundedRect: rect, cornerWidth: 34, cornerHeight: 34, transform: nil)
        context.addPath(path)
        context.setFillColor(color(hex, 0.92))
        context.fillPath()
        let inner = CGPath(roundedRect: rect.insetBy(dx: 26, dy: 26), cornerWidth: 18, cornerHeight: 18, transform: nil)
        context.addPath(inner)
        context.setFillColor(color(0xFFFFFF, 0.14))
        context.fillPath()
    }

    // Lens: dimmed surroundings, a clear circle and a ring.
    let center = CGPoint(x: 470, y: 560)
    let radius: CGFloat = 230
    context.saveGState()
    context.addRect(body)
    context.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    context.setFillColor(color(0x0A1024, 0.42))
    context.fillPath(using: .evenOdd)
    context.restoreGState()

    context.setLineWidth(46)
    context.setStrokeColor(color(0xF5F7FF))
    context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    context.setLineWidth(10)
    context.setStrokeColor(color(0x9FB4FF, 0.9))
    context.strokeEllipse(in: CGRect(x: center.x - radius + 34, y: center.y - radius + 34, width: (radius - 34) * 2, height: (radius - 34) * 2))

    // Handle.
    context.setLineCap(.round)
    context.setLineWidth(76)
    context.setStrokeColor(color(0xF5F7FF))
    context.move(to: CGPoint(x: center.x + radius * 0.74, y: center.y - radius * 0.74))
    context.addLine(to: CGPoint(x: 820, y: 214))
    context.strokePath()

    // Glint.
    context.setLineWidth(26)
    context.setStrokeColor(color(0xFFFFFF, 0.75))
    context.addArc(center: center, radius: radius - 80, startAngle: .pi * 0.62, endAngle: .pi * 0.92, clockwise: false)
    context.strokePath()
    context.restoreGState()

    let image = context.makeImage()!
    let representation = NSBitmapImageRep(cgImage: image)
    return representation.representation(using: .png, properties: [:])!
}

let entries: [(points: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
var images: [[String: String]] = []
for entry in entries {
    let pixels = entry.points * entry.scale
    let name = "icon_\(entry.points)x\(entry.points)\(entry.scale == 2 ? "@2x" : "").png"
    try render(size: pixels).write(to: output.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(entry.points)x\(entry.points)", "scale": "\(entry.scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: output.appendingPathComponent("Contents.json"))
print("Wrote \(entries.count) icon images to \(output.path)")
