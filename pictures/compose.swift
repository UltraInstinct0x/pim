// Puts screenshots into phones: compose <out> <width> <height> <light|dark> <title: 0|1> <phone height> <picture>...
import AppKit

let arguments = CommandLine.arguments
let (width, height, phone) = (Double(arguments[2])!, Double(arguments[3])!, Double(arguments[6])!)
let (isDark, hasTitle) = (arguments[4] == "dark", arguments[5] == "1")
let pictures = arguments[7...].map { NSImage(contentsOfFile: $0)! }
let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height), bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.current = context
context.imageInterpolation = .high

func color(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
func rounded(_ rect: NSRect, _ radius: Double) -> NSBezierPath { NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius) }

(isDark ? color(24, 30, 34) : color(222, 234, 240)).setFill()
NSRect(x: 0, y: 0, width: width, height: height).fill()
let ink = isDark ? NSColor.white : color(20, 32, 40)
let soft = isDark ? color(168, 186, 196) : color(70, 92, 104)
let (across, bezel) = (phone * 1206 / 2622, phone * 0.0125)

func draw(_ picture: NSImage, x: Double, y: Double) {
    let screen = NSRect(x: x, y: y, width: across, height: phone)
    let outer = rounded(screen.insetBy(dx: -bezel, dy: -bezel), across * 0.155 + bezel)
    context.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.5 : 0.22)
    shadow.shadowBlurRadius = phone * 0.035
    shadow.shadowOffset = NSSize(width: 0, height: -phone * 0.014)
    shadow.set()
    color(18, 19, 21).setFill()
    outer.fill()
    context.restoreGraphicsState()
    if isDark { color(72, 80, 86).setStroke(); outer.lineWidth = 2; outer.stroke() }
    context.saveGraphicsState()
    rounded(screen, across * 0.155).addClip()
    picture.draw(in: screen)
    context.restoreGraphicsState()
    let island = NSSize(width: across * 0.31, height: phone * 0.042)
    let top = y + phone - island.height - phone * 0.0165
    NSColor.black.setFill()
    rounded(NSRect(origin: NSPoint(x: x + (across - island.width) / 2, y: top), size: island), island.height / 2).fill()
}

/// The app's mark, as `AppMark` draws it; `tile` its ground, `round` false for the whole square of an icon.
func mark(x: Double, top: Double, size: Double, tile: NSColor = color(42, 101, 129), round: Bool = true) {
    let u = size / 100
    context.saveGraphicsState()
    tile.setFill()
    rounded(NSRect(x: x, y: top - size, width: size, height: size), round ? 23 * u : 0).fill()
    let turn = NSAffineTransform()
    turn.translateX(by: x + size / 2, yBy: top - size / 2)
    turn.rotate(byDegrees: -18)
    turn.concat()
    // From here the middle is the origin, up is up.
    NSColor.white.setFill()
    rounded(NSRect(x: -18 * u, y: -35 * u, width: 36 * u, height: 70 * u), 15 * u).fill()
    func circle(_ px: Double, _ py: Double, _ radius: Double) {
        NSBezierPath(ovalIn: NSRect(x: (px - 50 - radius) * u, y: (50 - py - radius) * u, width: 2 * radius * u, height: 2 * radius * u)).fill()
    }
    color(255, 138, 61).setFill()
    circle(50, 34, 9)
    tile.setFill()
    for (px, py) in [(43.0, 56.0), (57, 56), (43, 70), (57, 70)] { circle(px, py, 4) }
    context.restoreGraphicsState()
}

/// Without pictures it is the app's icon.
if pictures.isEmpty { mark(x: 0, top: height, size: width, tile: isDark ? color(16, 34, 44) : color(42, 101, 129), round: false) }

var left = 0.0
if hasTitle {
    let x = width * 0.055
    func write(_ words: String, _ size: Double, _ weight: NSFont.Weight, _ color: NSColor, top: Double) {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.02
        let text = NSAttributedString(string: words, attributes: [
            .font: NSFont.systemFont(ofSize: size * height, weight: weight), .foregroundColor: color, .paragraphStyle: style,
        ])
        let box = text.boundingRect(with: NSSize(width: width * 0.4, height: height), options: .usesLineFragmentOrigin)
        text.draw(with: NSRect(x: x, y: height * (1 - top) - box.height, width: width * 0.4, height: box.height), options: .usesLineFragmentOrigin)
    }
    mark(x: x, top: height * 0.86, size: height * 0.13)
    write("Pim", 0.05, .semibold, soft, top: 0.305)
    write("Use Pi Roam\nfrom your iPhone", 0.078, .semibold, ink, top: 0.375)
    write("An iPhone app and a small Pi plugin.\nYour agents keep running on your Mac.", 0.032, .regular, soft, top: 0.60)
    write("Unofficial. Pi Roam is made by Earendil.", 0.025, .medium, soft, top: 0.76)
    left = width * 0.42
}
let count = Double(pictures.count)
let gap = pictures.isEmpty ? 0 : (width - left - count * across - (hasTitle ? width * 0.045 : 0)) / (hasTitle ? count : count + 1)
for (index, picture) in pictures.enumerated() {
    draw(picture, x: left + gap * (Double(index) + (hasTitle ? 0.5 : 1)) + Double(index) * across, y: (height - phone) / 2)
}
context.flushGraphics()
try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: arguments[1]))
