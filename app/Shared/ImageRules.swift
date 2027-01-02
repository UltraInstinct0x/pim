import Foundation

/// What the app accepts of a transcript picture before decoding it: only raster image types, a bounded transfer, a
/// bounded pixel count, and a cache key scoped to the sign-in and session that asked for it. Pure, so the rules are
/// tested without a network or a simulator.
nonisolated enum ImageRules {
    /// The raster types a transcript picture may have (never HTML, SVG or another executable type).
    static let mimes: Set<String> = ["image/png", "image/jpeg", "image/webp", "image/gif"]
    /// The most bytes one picture may transfer into memory.
    static let transferLimit = 20 * 1024 * 1024
    /// The most pixels one side, and in all, before decoding.
    static let maxSide = 12_000
    static let maxPixels = 40_000_000
    /// The largest edge a picture is decoded at (the rest is scaled down off the main thread).
    static let maxDecodeEdge = 2_048

    static func allowedMime(_ mime: String?) -> Bool {
        guard let mime else { return false }
        return mimes.contains(mime.lowercased())
    }

    /// The media type of a Content-Type header: lower case, without its parameters.
    static func contentType(_ header: String?) -> String? {
        guard let header else { return nil }
        let type = header.split(separator: ";", maxSplits: 1).first.map(String.init) ?? header
        let trimmed = type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Whether `data` starts with the magic bytes its MIME type has (so an HTML or script body can't pass as a picture).
    static func matchesSignature(_ data: Data, mime: String) -> Bool {
        let bytes = [UInt8](data.prefix(12))
        switch mime.lowercased() {
        case "image/png":
            return bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        case "image/jpeg":
            return bytes.starts(with: [0xFF, 0xD8, 0xFF])
        case "image/gif":
            let head = String(bytes: bytes.prefix(6), encoding: .ascii)
            return head == "GIF87a" || head == "GIF89a"
        case "image/webp":
            guard bytes.count >= 12 else { return false }
            let riff = String(bytes: bytes[0..<4], encoding: .ascii)
            let webp = String(bytes: bytes[8..<12], encoding: .ascii)
            return riff == "RIFF" && webp == "WEBP"
        default:
            return false
        }
    }

    /// Whether a picture's dimensions are within what the app decodes.
    static func dimensionsAllowed(width: Int, height: Int) -> Bool {
        width > 0 && height > 0 && width <= maxSide && height <= maxSide && width * height <= maxPixels
    }

    /// The memory cache key of a picture: scoped to the sign-in and the session (and subagent) that asked for it.
    static func cacheKey(account: String, session: String, agent: String?, image: TranscriptImage) -> String {
        [account, session, agent ?? "", image.id].joined(separator: "\u{1F}")
    }
}
