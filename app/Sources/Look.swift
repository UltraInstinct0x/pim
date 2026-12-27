import SwiftUI

/// Pi Roam's look: its page's own colours in light and dark, its small corners and hairlines, and the typeface its own
/// face is made from. Sizes follow the text size the person reads at.
/// Not the main actor's: the system asks for a colour from the thread it draws on.
nonisolated enum Theme {
    static let canvas = color(0xFCFCFC, 0x1B1B1B)
    /// A message, the message box.
    static let fill = color(0xEEEEEE, 0x2E2E2E)
    static let text = color(0x111111, 0xF6F6F6)
    static let muted = color(0x5E5E5E, 0xABABAB)
    /// Hairlines between parts.
    static let line = color(0xE2E2E2, 0x464646)
    /// The edge of a control.
    static let edge = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.96, alpha: 0.12) : UIColor(white: 0.07, alpha: 0.1) })
    static let primary = color(0x2A6581, 0x4D9ABF)
    static let link = color(0x2A6581, 0x78B5D4)
    static let negative = color(0xA42C2D, 0xE89089)
    static let positive = color(0x2E6C4C, 0x75BE95)
    static let code = color(0x464646, 0xC6C6C6)
    /// The brand's four, for what works.
    static let brand = [color(0x4D9ABF), color(0xF08F88), color(0xF1BE58), color(0x83CCD2)]

    static let corner: CGFloat = 4

    private static func color(_ light: UInt32, _ dark: UInt32? = nil) -> Color {
        func make(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        guard let dark else { return Color(make(light)) }
        return Color(UIColor { $0.userInterfaceStyle == .dark ? make(dark) : make(light) })
    }

    /// The sheets' titles in the same face.
    @MainActor static func dress() {
        let traits = [UIFontDescriptor.TraitKey.weight: UIFont.Weight.semibold]
        let descriptor = UIFontDescriptor(fontAttributes: [.family: "Atkinson Hyperlegible Next", .traits: traits])
        let font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: UIFont(descriptor: descriptor, size: 17))
        UINavigationBar.appearance().titleTextAttributes = [.font: font]
    }
}

extension Font {
    static func pi(_ style: TextStyle) -> Font {
        let size: CGFloat = switch style {
        case .largeTitle: 30
        case .title: 26
        case .title2: 21
        case .title3: 19
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17
        }
        return .custom("Atkinson Hyperlegible Next", size: size, relativeTo: style)
    }
}

extension View {
    /// A flat part with a hairline around it, as Pi Roam's cards and controls are.
    func outlined(_ color: Color = Theme.line, corner: CGFloat = Theme.corner) -> some View {
        overlay { RoundedRectangle(cornerRadius: corner).strokeBorder(color) }
    }

    func onCanvas() -> some View { scrollContentBackground(.hidden).background(Theme.canvas.ignoresSafeArea()) }

    /// A sheet's ground and accents.
    func sheetLook() -> some View { font(.pi(.body)).foregroundStyle(Theme.text).tint(Theme.link).presentationBackground(Theme.canvas) }
}

/// The mark on the start screen and at the sidebar's foot. A build of one's own may bring another (`Local/`, see README).
struct Mark: View {
    var size: CGFloat = 56

    var body: some View {
        Group {
            if let own = UIImage(named: "OwnMark") {
                Image(uiImage: own).resizable().interpolation(.none).scaledToFit()
            } else {
                Canvas { context, area in
                    let cell = area.width / 5
                    let blocks: [(Double, Double, Double, Double, Color)] = [
                        (0, 0, 2, 1, Self.green), (0, 1, 1, 3, Self.green), (2, 1, 1, 3, Self.green),
                        (3, 0, 1, 1, Self.violet), (4, 1, 1, 2, Self.violet), (4, 3, 1, 1, Self.ember),
                    ]
                    for (x, y, width, height, color) in blocks {
                        context.fill(Path(CGRect(x: x * cell, y: y * cell, width: width * cell, height: height * cell)), with: .color(color))
                    }
                }
                .aspectRatio(5 / 4, contentMode: .fit)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static let green = Color(red: 72 / 255, green: 163 / 255, blue: 132 / 255)
    private static let violet = Color(red: 134 / 255, green: 104 / 255, blue: 184 / 255)
    private static let ember = Color(red: 255 / 255, green: 138 / 255, blue: 61 / 255)
}

/// Something works: six dots, a light in the brand's colours going around them.
struct Comet: View {
    var size: CGFloat = 15
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: still)) { time in
            let turn = still ? 0 : time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2 * 6
            Canvas { context, area in
                let dot = area.height * 0.22
                // Around the edge of two columns of three.
                for (index, place) in [(0, 0), (1, 0), (1, 1), (1, 2), (0, 2), (0, 1)].enumerated() {
                    let behind = (turn - Double(index) + 6).truncatingRemainder(dividingBy: 6)
                    let spot = CGRect(
                        x: area.width / 2 + (CGFloat(place.0) - 0.5) * area.height * 0.38 - dot / 2,
                        y: CGFloat(place.1) * area.height * 0.38 + area.height * 0.01, width: dot, height: dot)
                    context.fill(Path(ellipseIn: spot), with: .color(Theme.brand[index % 4].opacity(max(0.22, 1 - behind / 4))))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Working")
    }
}

struct Notice: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.pi(.subheadline))
            .foregroundStyle(Theme.negative)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An icon to press, as large as a finger.
struct IconButton: View {
    let title: String
    let icon: String
    var size: CGFloat = 18
    let action: () -> Void

    init(_ title: String, _ icon: String, size: CGFloat = 18, action: @escaping () -> Void) {
        (self.title, self.icon, self.size, self.action) = (title, icon, size, action)
    }

    var body: some View {
        Button(action: action) { IconLabel(icon: icon, size: size) }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
    }
}

struct IconLabel: View {
    let icon: String
    var size: CGFloat = 18

    var body: some View {
        Image(systemName: icon).font(.system(size: size)).frame(width: 44, height: 44).contentShape(.rect)
    }
}

extension Date {
    /// "44m", "6h", "3d": how long ago, as short as it gets.
    var ago: String {
        let minutes = max(0, Int(-timeIntervalSinceNow / 60))
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 60 * 24 { return "\(minutes / 60)h" }
        return "\(minutes / (60 * 24))d"
    }
}
