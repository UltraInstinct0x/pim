import GenuiWidget
import SwiftUI

/// Type and ground as Pi Roam’s page has them: Atkinson Hyperlegible Next, which its own face is made from, and its two
/// canvases. Sizes stay the system’s, so text follows the size the person reads at.
extension Font {
    nonisolated static func pi(_ style: TextStyle) -> Font {
        let size: CGFloat = switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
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

enum Look {
    /// The ground as a UIKit colour too, for Pele's `--pele-bg` in a diagram.
    static let canvasColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.106, alpha: 1) : UIColor(white: 0.988, alpha: 1) }
    static let canvas = Color(canvasColor)
    static let added = Color(red: 72 / 255, green: 163 / 255, blue: 132 / 255)
}

// The Home Screen widgets' Genui palette: the same Pixel blue and green, the system's orange and red, and Atkinson
// Hyperlegible Next (which the widget bundle carries too).
extension GenuiWidgetTheme {
    static let pim = GenuiWidgetTheme(
        accent: Pixel.blue,
        success: Pixel.green,
        warning: .orange,
        danger: .red,
        surface: Color(.secondarySystemBackground),
        wash: Color(.tertiarySystemFill),
        border: Color(.separator).opacity(0.6),
        cornerRadius: 12,
        fonts: .named("Atkinson Hyperlegible Next")
    )
}
