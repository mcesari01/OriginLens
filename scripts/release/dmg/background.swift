// Draws the background of the OriginLens disk image window: where to drag the app, and what macOS does the first
// time it opens an app that Apple has not notarized.
//
// Usage: swift scripts/release/dmg/background.swift <output-folder>
// Writes background.png (640 × 520 points) and background@2x.png; dmgbuild joins them into one HiDPI TIFF.
// The icon centres below must match icon_locations in settings.py.
//
// Everything that matters sits in the top 440 points. The rest only continues the gradient: people who keep the
// Finder's path bar and status bar turned on see them over the bottom of the window, and those bars must not hide
// the instructions.
import AppKit

let size = NSSize(width: 640, height: 520)
let appCentre = NSPoint(x: 160, y: 176)
let applicationsCentre = NSPoint(x: 480, y: 176)

let ink = NSColor(hex: 0x15192A)
let muted = NSColor(hex: 0x4C556B)
let accent = NSColor(hex: 0x3D5BD9)

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// Finder measures icon positions from the top left; AppKit draws from the bottom left.
func flip(_ y: CGFloat) -> CGFloat { size.height - y }

func drawText(_ text: String, font: NSFont, color: NSColor, in rect: NSRect, alignment: NSTextAlignment) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    paragraph.lineBreakMode = .byWordWrapping
    paragraph.lineSpacing = 2
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    NSAttributedString(string: text, attributes: attributes).draw(with: rect, options: [.usesLineFragmentOrigin])
}

func draw() {
    let bounds = NSRect(origin: .zero, size: size)
    NSGradient(starting: NSColor(hex: 0xF8F9FC), ending: NSColor(hex: 0xE7EAF2))!.draw(in: bounds, angle: -90)

    drawText(
        "Drag OriginLens into Applications",
        font: .systemFont(ofSize: 19, weight: .semibold),
        color: ink,
        in: NSRect(x: 0, y: flip(56), width: size.width, height: 28),
        alignment: .center
    )

    // Soft wells behind the two icons.
    for centre in [appCentre, applicationsCentre] {
        let well = NSBezierPath(
            roundedRect: NSRect(x: centre.x - 82, y: flip(centre.y) - 104, width: 164, height: 182),
            xRadius: 34,
            yRadius: 34
        )
        NSColor(hex: 0xFFFFFF, alpha: 0.62).setFill()
        well.fill()
        NSColor(hex: 0x15192A, alpha: 0.07).setStroke()
        well.lineWidth = 1
        well.stroke()
    }

    // The arrow from the app to Applications.
    let y = flip(appCentre.y)
    let start = appCentre.x + 96
    let end = applicationsCentre.x - 96
    let shaft = NSBezierPath()
    shaft.move(to: NSPoint(x: start, y: y))
    shaft.line(to: NSPoint(x: end - 3, y: y))
    let head = NSBezierPath()
    head.move(to: NSPoint(x: end - 18, y: y + 15))
    head.line(to: NSPoint(x: end, y: y))
    head.line(to: NSPoint(x: end - 18, y: y - 15))
    accent.setStroke()
    for path in [shaft, head] {
        path.lineWidth = 6
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }

    // What to expect on the first launch.
    let panel = NSRect(x: 40, y: flip(424), width: size.width - 80, height: 124)
    let panelPath = NSBezierPath(roundedRect: panel, xRadius: 14, yRadius: 14)
    NSColor(hex: 0xFFFFFF, alpha: 0.78).setFill()
    panelPath.fill()
    NSColor(hex: 0x15192A, alpha: 0.08).setStroke()
    panelPath.lineWidth = 1
    panelPath.stroke()

    let inset = panel.insetBy(dx: 20, dy: 14)
    drawText(
        "The first time you open it",
        font: .systemFont(ofSize: 13, weight: .semibold),
        color: ink,
        in: NSRect(x: inset.minX, y: inset.maxY - 18, width: inset.width, height: 18),
        alignment: .left
    )
    drawText(
        "OriginLens is a free public beta and is not notarized by Apple, so macOS blocks it at first. In System "
            + "Settings › Privacy & Security, choose Open Anyway (an administrator may need to confirm), then open "
            + "OriginLens again. macOS asks again after each update, and Full Disk Access may need to be granted "
            + "again.",
        font: .systemFont(ofSize: 12),
        color: muted,
        in: NSRect(x: inset.minX, y: inset.minY, width: inset.width, height: inset.height - 24),
        alignment: .left
    )
}

func render(scale: CGFloat) -> Data {
    guard let blank = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width * scale),
        pixelsHigh: Int(size.height * scale),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let bitmap = blank.retagging(with: .sRGB) else {
        fatalError("could not create a bitmap")
    }
    bitmap.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("could not encode PNG") }
    return png
}

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: swift background.swift <output-folder>\n".utf8))
    exit(64)
}
let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
do {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try render(scale: 1).write(to: folder.appendingPathComponent("background.png"))
    try render(scale: 2).write(to: folder.appendingPathComponent("background@2x.png"))
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
