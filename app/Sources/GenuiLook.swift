import GenuiKit
import SwiftUI

extension GenuiTheme {
    /// Pi Roam's page in the app's own palette and face: Pixel blue and green for accented and settled things, the
    /// system's orange and red for warnings and faults, and the app's Atkinson Hyperlegible Next for text.
    static let pim = GenuiTheme(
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
