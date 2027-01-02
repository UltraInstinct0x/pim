import GenuiKit
import Observation
import SwiftUI
import UIKit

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

/// Where a `dsh-ui` block's link goes on Pim: web and mail addresses open in the system's browser, as Markdown's
/// links do; a workspace file has no viewer in Pim, so its press says so instead of doing nothing.
@MainActor @Observable final class GenuiLinks {
    /// The path of a file link the person pressed that Pim cannot open here; nil when none is waiting to be said.
    var unopened: String?

    /// The host hook GenuiKit hands a block's link to.
    var handler: GenuiLinkHandler {
        { [weak self] target in self?.open(target) }
    }

    func open(_ target: GenuiLinkTarget) {
        switch target {
        case .external(let href):
            guard let url = URL(string: href) else { return }
            UIApplication.shared.open(url)
        case .file(let path, _):
            unopened = path
        case .invalid:
            break
        }
    }
}
