import GenuiWidget
import SwiftUI
import UIKit

/// Where a widget's `image` and `avatar` nodes (and image backgrounds) get their pixels: a file the app left in the
/// App Group's `widget-images/<id>` folder, or an image in the bundle's asset catalog. Nil draws GenuiWidget's
/// widget-safe placeholder (a glyph, or the person's initial for an avatar with a name). No network, ever.
nonisolated struct WidgetImages: Sendable {
    let container: URL?
    let bundle: Bundle

    static let shared = WidgetImages(container: WidgetStore.container, bundle: .main)

    /// The package's image provider.
    var provider: GenuiWidgetImageProvider {
        { id in self.image(named: id) }
    }

    func image(named source: String) -> Image? {
        if let url = WidgetImageRules.url(container: container, source: source),
           let data = try? Data(contentsOf: url, options: .mappedIfSafe),
           data.count <= WidgetImageRules.maxBytes,
           let image = UIImage(data: data) {
            return Image(uiImage: image)
        }
        let file = WidgetImageRules.fileName(source)
        if let file, let image = UIImage(named: file, in: bundle, compatibleWith: nil) {
            return Image(uiImage: image)
        }
        if let image = UIImage(named: source, in: bundle, compatibleWith: nil) {
            return Image(uiImage: image)
        }
        return nil
    }
}
