import CoreGraphics
import Foundation
import ImageIO

/// Checks that hiding a countdown's digits changed a snapshot only inside the timer's own box: the renderer keeps the
/// timer lift only when the masked capture differs from the full capture inside the box and stays the same outside
/// it (a mask that changes the artwork keeps the full snapshot instead).
nonisolated enum WidgetTimerMaskAudit {
    struct Pixels: Sendable {
        let bytes: [UInt8]
        let width: Int
        let height: Int
    }

    /// The snapshot's RGBA pixels (sRGB, premultiplied) decoded from its PNG data; nil when it does not decode.
    static func decode(_ data: Data) -> Pixels? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            // A CGBitmapContext's draw already writes the image's top row to buffer row 0, so the buffer is in the
            // DOM's top-left orientation. Flipping the context here would mirror the pixels vertically and move the
            // hidden digits' changes away from their top-left audit rect.
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return Pixels(bytes: bytes, width: width, height: height)
    }

    /// Whether the difference between the full and masked captures is confined to `rect` (in canvas points), with a
    /// small margin for antialiasing and the digits' paint: changed pixels inside must exist, changed pixels outside
    /// must be at most `outsideFraction` of the outside pixels.
    static func localized(
        basePNG: Data,
        maskedPNG: Data,
        canvas: CGSize,
        rect: CGRect,
        fontSize: Double,
        scale: CGFloat = WidgetSnapshotRules.pixelScale
    ) -> Bool {
        guard let base = decode(basePNG), let masked = decode(maskedPNG),
              base.width == masked.width, base.height == masked.height,
              base.width == masked.width, base.bytes.count == masked.bytes.count else { return false }
        let expectedWidth = Int((canvas.width * scale).rounded())
        let expectedHeight = Int((canvas.height * scale).rounded())
        guard base.width == expectedWidth, base.height == expectedHeight else { return false }
        let margin = max(2.0, fontSize * 0.15)
        let pixelRect = CGRect(
            x: (rect.minX - margin) * scale,
            y: (rect.minY - margin) * scale,
            width: (rect.width + margin * 2) * scale,
            height: (rect.height + margin * 2) * scale
        )
        return localized(
            base: base.bytes,
            masked: masked.bytes,
            width: base.width,
            height: base.height,
            rect: pixelRect
        )
    }

    /// The pixel-buffer rule, tested without PNG encoding: pixels inside `rect` (pixel coordinates) must change
    /// notably; pixels outside may change only in a negligible fraction (antialiasing/rounding noise).
    static func localized(
        base: [UInt8],
        masked: [UInt8],
        width: Int,
        height: Int,
        rect: CGRect,
        threshold: Int = 12,
        outsideFraction: Double = 0.0005,
        insideFraction: Double = 0.002
    ) -> Bool {
        guard width > 0, height > 0, base.count == width * height * 4, masked.count == base.count else { return false }
        let minX = max(0, Int(rect.minX.rounded(.down)))
        let maxX = min(width, Int(rect.maxX.rounded(.up)))
        let minY = max(0, Int(rect.minY.rounded(.down)))
        let maxY = min(height, Int(rect.maxY.rounded(.up)))
        guard maxX > minX, maxY > minY else { return false }
        let insideArea = (maxX - minX) * (maxY - minY)
        let total = width * height
        let outsideArea = total - insideArea
        var insideChanged = 0
        var outsideChanged = 0
        base.withUnsafeBufferPointer { baseBuffer in
            masked.withUnsafeBufferPointer { maskedBuffer in
                guard let a = baseBuffer.baseAddress, let b = maskedBuffer.baseAddress else { return }
                for y in 0..<height {
                    let row = y * width
                    for x in 0..<width {
                        let index = (row + x) * 4
                        let changed = abs(Int(a[index]) - Int(b[index])) > threshold
                            || abs(Int(a[index + 1]) - Int(b[index + 1])) > threshold
                            || abs(Int(a[index + 2]) - Int(b[index + 2])) > threshold
                            || abs(Int(a[index + 3]) - Int(b[index + 3])) > threshold
                        guard changed else { continue }
                        if x >= minX, x < maxX, y >= minY, y < maxY {
                            insideChanged += 1
                        } else {
                            outsideChanged += 1
                        }
                    }
                }
            }
        }
        let outsideLimit = Int(Double(outsideArea) * outsideFraction)
        let insideMinimum = max(4, Int(Double(insideArea) * insideFraction))
        return outsideChanged <= outsideLimit && insideChanged >= insideMinimum
    }
}
