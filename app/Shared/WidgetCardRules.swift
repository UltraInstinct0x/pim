import Foundation

/// The pure parts of a widget card and its full-screen sheet: the height the card clamps its frame to, the version
/// the sheet opens, and the checks that the frame's address stays on its Pi. Pure, so they are tested without a
/// simulator or a Pi.
nonisolated enum WidgetCardRules {
    /// The shortest a card shows its frame at, even before the page has laid out.
    static let minimumHeight: CGFloat = 80
    /// The tallest a card grows in the transcript (about three screens). A card is a preview: a widget taller than
    /// this is read full screen, where its page scrolls; the card itself only scrolls past the cap so none of the
    /// content is ever clipped or out of reach.
    static let cardCap: CGFloat = 2400

    /// The height the card gives its frame for content `content` points tall, clamped to `minimumHeight ... cap`.
    static func cardHeight(forContent content: CGFloat, cap: CGFloat = cardCap) -> CGFloat {
        min(max(content, minimumHeight), cap)
    }

    /// Whether content taller than the card's cap scrolls inside the card instead of growing it further.
    static func cardScrolls(content: CGFloat, cap: CGFloat = cardCap) -> Bool {
        content > cap
    }

    /// The version a widget's full-screen sheet opens: the one the card resolved and shows, or the send's own when
    /// the card has none yet (the sheet then asks for the newest).
    static func openingVersion(card: Int?, item: Int?) -> Int? {
        card ?? item
    }

    /// Whether `url` is on `origin` (the same scheme, host and port): the sign-in token in its query goes nowhere else.
    static func onSamePi(_ url: URL, _ origin: URL) -> Bool {
        url.scheme == origin.scheme && url.host() == origin.host() && url.port == origin.port
    }

    /// The port `c` names, with the scheme's default when it names none.
    static func port(_ c: URLComponents) -> Int? {
        if let p = c.port { return p }
        switch c.scheme?.lowercased() {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }

    /// Whether two addresses share scheme, host and port: the same Pi.
    static func sameOrigin(_ a: URLComponents, _ b: URLComponents) -> Bool {
        a.scheme?.lowercased() == b.scheme?.lowercased()
            && a.host?.lowercased() == b.host?.lowercased()
            && port(a) == port(b)
    }

    /// Whether `url` is a frame of the widgets plugin's route on the same Pi as `loaded`: the only subframe a host
    /// page loads (its iframe), and the only other page a snapshot's web view may load.
    static func isFrameAddress(_ url: URL, like loaded: URL?) -> Bool {
        guard let loaded,
              let ac = URLComponents(url: url.absoluteURL, resolvingAgainstBaseURL: true),
              let bc = URLComponents(url: loaded.absoluteURL, resolvingAgainstBaseURL: true) else { return false }
        return sameOrigin(ac, bc) && ac.percentEncodedPath.hasPrefix("/x/pi.html-widgets/frame/")
    }

    /// Whether two addresses name the same resource: scheme, host, port, path and query equal. `URL ==` is not
    /// enough here: the address built from the plugin's relative path keeps the Pi as its base URL, while WebKit's
    /// request URL is absolute without one, and Foundation counts the two unequal (the first load was cancelled).
    static func sameAddress(_ a: URL, _ b: URL?) -> Bool {
        guard let b,
              let ac = URLComponents(url: a.absoluteURL, resolvingAgainstBaseURL: true),
              let bc = URLComponents(url: b.absoluteURL, resolvingAgainstBaseURL: true) else { return false }
        return sameOrigin(ac, bc)
            && ac.percentEncodedPath == bc.percentEncodedPath
            && ac.percentEncodedQuery == bc.percentEncodedQuery
    }
}
