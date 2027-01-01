import SwiftUI

extension Look {
    /// The bars' titles in the same face.
    static func dress() {
        func face(_ size: CGFloat, _ weight: UIFont.Weight, _ style: UIFont.TextStyle) -> UIFont {
            let traits = [UIFontDescriptor.TraitKey.weight: weight]
            let descriptor = UIFontDescriptor(fontAttributes: [.family: "Atkinson Hyperlegible Next", .traits: traits])
            return UIFontMetrics(forTextStyle: style).scaledFont(for: UIFont(descriptor: descriptor, size: size))
        }
        UINavigationBar.appearance().titleTextAttributes = [.font: face(17, .semibold, .headline)]
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: face(34, .bold, .largeTitle)]
    }
}

extension View {
    /// A screen's ground.
    func onCanvas() -> some View { scrollContentBackground(.hidden).background(Look.canvas.ignoresSafeArea()) }
}
