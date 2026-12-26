import SwiftUI

/// A 5 × 5 pixel mark made from an id: the same session looks the same everywhere, and unlike its neighbours.
struct Glyph: View {
    let seed: String
    @ScaledMetric private var size: CGFloat

    init(_ seed: String, size: CGFloat = 28) {
        self.seed = seed
        _size = ScaledMetric(wrappedValue: size)
    }

    var body: some View {
        PixelGrid(cells: Self.cells(seed), columns: 5)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// Mirrored left to right, in a main colour with a second one for accents.
    private static func cells(_ seed: String) -> [Color?] {
        // FNV-1a: `Hasher` is seeded anew at each launch.
        var bits = seed.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        bits ^= bits >> 31
        let main = Int(bits % 4)
        let accent = (main + 1 + Int((bits >> 8) % 3)) % 4
        var cells = [Color?](repeating: nil, count: 25)
        for index in 0..<15 {
            let (row, column) = (index / 3, index % 3)
            let roll = (bits >> (16 + UInt64(index) * 3)) & 7
            let color: Color? = roll < 3 ? nil : roll == 7 ? Pixel.palette[accent] : Pixel.palette[main]
            cells[row * 5 + column] = color
            cells[row * 5 + 4 - column] = color
        }
        // The spine is always there, so no mark comes out nearly empty.
        for row in [1, 2, 3] where cells[row * 5 + 2] == nil { cells[row * 5 + 2] = Pixel.palette[main] }
        return cells
    }
}

/// Pim's mark: a little remote control. Drawn as the app's icon is (`pictures/compose.swift` draws it too).
struct AppMark: View {
    var size: CGFloat = 52

    var body: some View {
        // A mark of one's own (`Personal`) takes its place.
        if let own = UIImage(named: "PersonalMark") {
            Image(uiImage: own).resizable().interpolation(.none).frame(width: size, height: size).accessibilityHidden(true)
        } else {
            drawn
        }
    }

    /// The app's name, as the Home Screen has it.
    static var name: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "This app" }

    private var drawn: some View {
        Canvas { context, canvas in
            let u = canvas.width / 100
            func circle(_ x: Double, _ y: Double, _ radius: Double) -> Path {
                Path(ellipseIn: CGRect(x: (x - radius) * u, y: (y - radius) * u, width: 2 * radius * u, height: 2 * radius * u))
            }
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: canvas), cornerRadius: 23 * u, style: .continuous), with: .color(Pixel.action))
            context.translateBy(x: canvas.width / 2, y: canvas.height / 2)
            context.rotate(by: .degrees(18))
            context.translateBy(x: -canvas.width / 2, y: -canvas.height / 2)
            context.fill(Path(roundedRect: CGRect(x: 32 * u, y: 15 * u, width: 36 * u, height: 70 * u), cornerRadius: 15 * u, style: .continuous), with: .color(.white))
            context.fill(circle(50, 34, 9), with: .color(Pixel.ember))
            for (x, y) in [(43.0, 56.0), (57, 56), (43, 70), (57, 70)] { context.fill(circle(x, y, 4), with: .color(Pixel.action)) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

enum Pixel {
    static let coral = Color(red: 228 / 255, green: 138 / 255, blue: 122 / 255)
    static let teal = Color(red: 0.57, green: 0.80, blue: 0.82)
    static let blue = Color(red: 79 / 255, green: 142 / 255, blue: 179 / 255)
    static let yellow = Color(red: 234 / 255, green: 182 / 255, blue: 93 / 255)
    /// What is ready to press or new: as Pi's page colours its send button.
    static let action = Color(red: 42 / 255, green: 101 / 255, blue: 129 / 255)
    static let ember = Color(red: 255 / 255, green: 138 / 255, blue: 61 / 255)
    static let palette = [coral, teal, blue, yellow]
}

struct PixelGrid: View {
    let cells: [Color?]
    let columns: Int
    /// The space around a cell, as a part of it.
    var gap = 0.04

    var body: some View {
        Canvas { context, size in
            let cell = size.width / CGFloat(columns)
            for (index, color) in cells.enumerated() {
                guard let color else { continue }
                let origin = CGPoint(x: CGFloat(index % columns) * cell, y: CGFloat(index / columns) * cell)
                let square = CGRect(origin: origin, size: CGSize(width: cell, height: cell))
                context.fill(Path(square.insetBy(dx: cell * gap, dy: cell * gap)), with: .color(color))
            }
        }
    }
}
