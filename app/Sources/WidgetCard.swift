import SwiftUI
import UIKit
import WebKit

/// The one-time frame address of a widget version, with the newest version and its error count when the plugin gives
/// them (an older plugin sends only the address; the session's widget list is read then).
private struct WidgetLoadedFrame {
    let address: URL
    let version: Int
    let newest: Int?
    let errors: Int?
}

/// A widget opening: what the card's full-screen sheet needs, one fresh value for each time it opens.
private struct WidgetOpening: Identifiable {
    let id = UUID()
    let widget: String
    let name: String
    let version: Int?
    let session: String
}

/// Asks the plugin for a fresh one-time frame address of `widget` in `session` (version `version`, or the newest when
/// left out), resolves it on the Pi and checks it stays there: the token in its query goes nowhere else.
@MainActor private func loadWidgetFrame(client: PiClient, widget: String, session: String, version: Int?) async throws -> WidgetLoadedFrame {
    let frame = try await client.widgetFrame(widget, in: session, version: version)
    guard let url = URL(string: frame.url, relativeTo: client.account.origin),
          WidgetCard.onSamePi(url, client.account.origin) else {
        throw PiError.refused("The widget’s address isn’t this Pi.")
    }
    var newest = frame.newestVersion
    var errors = frame.errors
    if newest == nil || errors == nil,
       let list = try? await client.widgets(in: session),
       let row = list.first(where: { $0.id == widget }) {
        newest = row.version
        errors = row.errors
    }
    return WidgetLoadedFrame(address: url, version: frame.version, newest: newest, errors: errors)
}

/// A widget's send on a session's screen: the widget itself, in a web view of its own, with the value it sent.
///
/// The widget's HTML never enters Pi's page. The card loads the one-time address of the widgets plugin's own frame
/// route (`/x/pi.html-widgets/frame/…`), which serves the HTML under the policy that sandboxes it — scripts and modals
/// on, an origin of its own (`allow-same-origin` off: no sign-in, no storage, no way back into the Pi) — with the
/// bridge in front. The address's token opens once and lasts a minute, so every load asks for a fresh one; the web
/// view keeps nothing between loads (`WKWebsiteDataStore.nonPersistent()`), as Pi's page does (`PiPage`), and is
/// given none of the person's sign-in.
struct WidgetCard: View {
    let item: Item
    /// The session the widget lives in: where its frame is asked for.
    var session = ""
    @Environment(SessionsModel.self) private var model
    /// The address the frame is loaded from now, and the version it serves.
    @State private var address: URL?
    @State private var version: Int?
    /// The widget's newest version, and how many errors that version reported in open frames.
    @State private var newest: Int?
    @State private var errors = 0
    @State private var failure: String?
    @State private var height: CGFloat = 180
    /// Counts the loads asked for: a new count asks the plugin for a fresh address.
    @State private var loads = 0
    /// The widget opened full screen, freshly made each time: a new one asks for its own frame address.
    @State private var opening: WidgetOpening?

    private var widget: String { item.widget ?? "" }
    private var shown: Int { version ?? item.version ?? 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            strip
            Divider()
            // The failure comes first: a web view that failed keeps its address, and its notice must replace it.
            if let failure {
                Notice(text: failure).padding(14)
            } else if let address {
                WidgetWebView(address: address, mode: .card(height: $height), failure: $failure, onTap: openWidget)
                    .frame(height: height)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
            if let json = item.json, !json.isEmpty {
                Text(json)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(.fill.quaternary, in: .rect(cornerRadius: 16))
        // The web view, an opaque white rectangle, is the card's last child when there is no JSON line: without
        // the clip its square bottom corners would sit outside the rounded card and its border.
        .clipShape(.rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.separator, lineWidth: 0.5) }
        .task(id: loads) { await load() }
        .fullScreenCover(item: $opening) { opening in
            WidgetSheet(widget: opening.widget, name: opening.name, version: opening.version, session: opening.session)
                .id(opening.id)
        }
    }

    private var strip: some View {
        HStack(spacing: 6) {
            Image(systemName: "square.grid.2x2")
                .font(.pi(.footnote))
                .foregroundStyle(.secondary)
            Text(item.name ?? "Widget").font(.pi(.footnote).weight(.semibold)).lineLimit(1)
            Text("Version \(shown)").font(.pi(.footnote)).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if errors > 0, newest == nil || newest == shown {
                Label("\(errors)", systemImage: "exclamationmark.triangle")
                    .font(.pi(.caption))
                    .foregroundStyle(.red)
                    .accessibilityLabel(errors == 1 ? "1 error" : "\(errors) errors")
            }
            Button(action: openWidget) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.pi(.footnote))
                    .frame(width: 28, height: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(widget.isEmpty)
            .accessibilityLabel("Open widget full screen")
            Button { loads += 1 } label: {
                Image(systemName: "arrow.clockwise").font(.pi(.footnote))
                    .frame(width: 28, height: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Reload widget")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
    }

    /// Asks for a fresh one-time address, and with it the widget's newest version and its errors; the frame loads then.
    private func load() async {
        guard !widget.isEmpty else {
            failure = "This widget’s send doesn’t say which widget it came from."
            return
        }
        failure = nil
        address = nil
        height = 180
        do {
            // The version the send came from is the one its value belongs to: the card asks for it, not the newest.
            let frame = try await loadWidgetFrame(client: model.client, widget: widget, session: session, version: item.version)
            version = frame.version
            if let newestVersion = frame.newest { newest = newestVersion }
            if let reported = frame.errors { errors = reported }
            address = frame.address
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            failure = error.localizedDescription
        }
    }

    /// Opens this widget full screen in its own sheet, with a fresh one-time frame address.
    private func openWidget() {
        guard !widget.isEmpty else { return }
        opening = WidgetOpening(widget: widget, name: item.name ?? "Widget", version: item.version, session: session)
    }

    /// Whether `url` is on `origin` (the same scheme, host and port): the sign-in token in its query goes nowhere else.
    fileprivate static func onSamePi(_ url: URL, _ origin: URL) -> Bool {
        url.scheme == origin.scheme && url.host() == origin.host() && url.port == origin.port
    }
}

/// The widget's frame in a web view of its own: it keeps nothing between loads and has none of Pi's page. In a card it
/// takes the height its page lays out at, so the transcript scrolls and not the frame (until the page is taller than
/// the card's cap, when the card scrolls inside); full screen it fills the screen and scrolls its page.
private struct WidgetWebView: UIViewRepresentable {
    enum Mode {
        /// In the chat: the page measures itself into `height`.
        case card(height: Binding<CGFloat>)
        /// Full screen: fills the given space and the page scrolls inside it.
        case full
    }

    let address: URL
    let mode: Mode
    @Binding var failure: String?
    /// Called when the widget area is tapped (the card opens its full-screen sheet), if set.
    var onTap: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        switch mode {
        case .card(let height):
            Coordinator(height: height, failure: $failure, onTap: onTap)
        case .full:
            Coordinator(height: nil, failure: $failure, onTap: nil)
        }
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // In memory alone and empty: the frame keeps nothing, and nothing of Pi's page is here for it to see.
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.userContentController.addUserScript(Coordinator.viewport)
        if !context.coordinator.fills {
            // The page's own height comes to the card as a message from the script below: a widget grows and shrinks
            // as it draws, and the web view's scroll view does not report its page's height here (it scales it with
            // its layout). Full screen fills its space already; the page scrolls there instead.
            configuration.userContentController.add(context.coordinator, name: Coordinator.heightMessage)
            configuration.userContentController.addUserScript(Coordinator.measure)
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        // Opaque white, as a browser's page: a widget's HTML assumes the default page canvas (it sets no background of
        // its own), and a non-opaque, clear web view drew nothing at all of the frame — its page stayed blank.
        view.isOpaque = true
        view.backgroundColor = .white
        view.scrollView.isScrollEnabled = context.coordinator.fills
        view.scrollView.bounces = context.coordinator.fills
        view.scrollView.contentInsetAdjustmentBehavior = .never
        if context.coordinator.tappable {
            let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
            tap.cancelsTouchesInView = false
            tap.delegate = context.coordinator
            view.addGestureRecognizer(tap)
        }
        context.coordinator.load(address, in: view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.load(address, in: view)
    }

    /// The page is gone with the view: its height messages have no one left to reach.
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.heightMessage)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, UIGestureRecognizerDelegate {
        /// The script message the page posts its height in.
        static let heightMessage = "pimWidgetHeight"

        /// Gives a page that names no viewport the card's own width: without a viewport meta iOS lays the page out in
        /// a 980 CSS pixel wide layout viewport and scales it down to the card (`visualViewport.scale` ≈ 0.37 in a
        /// 362 pt card), so a widget written as the plugin's README shows it (no viewport meta) drew at about a third
        /// of its size, and its height in CSS pixels was nearly three times what it takes on screen. A page that has
        /// a viewport meta of its own keeps it.
        static let viewport = WKUserScript(
            source: """
                (() => {
                  const add = () => {
                    if (!document.documentElement) return false;
                    if (document.querySelector('meta[name="viewport" i]')) return true;
                    const meta = document.createElement('meta');
                    meta.name = 'viewport';
                    meta.content = 'width=device-width, initial-scale=1';
                    (document.head || document.documentElement).appendChild(meta);
                    return true;
                  };
                  if (!add()) addEventListener("readystatechange", add);
                })();
                """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )

        /// Measures the page's content as it lays out and posts each change: the card is as tall as what the widget
        /// draws, and no taller. The measure is the body's margin box widened to the margin boxes of its in-flow
        /// children, whose edge margins collapse through the body and stick out of its box; multiplied by the page's
        /// visual scale, so the card gets the points the content takes on screen (scale 1 with a viewport meta; a
        /// page that asks for a wider layout keeps the height it really shows). `document.documentElement.scrollHeight`
        /// would not do: it never goes below the viewport, so a page that shrank could not tell the card. A page that
        /// sizes itself to the viewport (`height: 100vh`, `min-height: 100vh`) keeps the height the card had when it
        /// loaded, its body being as tall as the view itself; its content is not clipped, and a body whose content
        /// needs more than 100vh grows past it and the card follows.
        static let measure = WKUserScript(
            source: """
                (() => {
                  const tell = () => {
                    const body = document.body;
                    if (!body) return;
                    const style = getComputedStyle(body);
                    const rect = body.getBoundingClientRect();
                    let top = rect.top - (parseFloat(style.marginTop) || 0);
                    let bottom = rect.bottom + (parseFloat(style.marginBottom) || 0);
                    for (const child of body.children) {
                      const childStyle = getComputedStyle(child);
                      if (childStyle.display === "none" || childStyle.position === "absolute" || childStyle.position === "fixed") continue;
                      const childRect = child.getBoundingClientRect();
                      top = Math.min(top, childRect.top - (parseFloat(childStyle.marginTop) || 0));
                      bottom = Math.max(bottom, childRect.bottom + (parseFloat(childStyle.marginBottom) || 0));
                    }
                    const scale = (window.visualViewport && window.visualViewport.scale) || 1;
                    const height = Math.max(0, Math.ceil((bottom - top) * scale));
                    try { window.webkit.messageHandlers.\(heightMessage).postMessage(height); } catch {}
                  };
                  const observer = new ResizeObserver(tell);
                  const watch = () => { if (document.body) observer.observe(document.body); tell(); };
                  if (document.readyState === "loading") addEventListener("DOMContentLoaded", watch); else watch();
                  addEventListener("load", tell);
                  if (document.fonts && document.fonts.ready) document.fonts.ready.then(tell);
                })();
                """,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )

        /// The tallest a card grows before the page scrolls inside it instead (several screens of content).
        static let cardCap: CGFloat = 4000

        private let height: Binding<CGFloat>?
        private let failure: Binding<String?>
        private let onTap: (() -> Void)?
        /// The address the view holds now: a new one (a reload's fresh token) loads, the same one is left alone.
        private var loaded: URL?
        /// The view whose page is measured, to let a page taller than the card's cap scroll inside it.
        private weak var view: WKWebView?

        init(height: Binding<CGFloat>?, failure: Binding<String?>, onTap: (() -> Void)?) {
            self.height = height
            self.failure = failure
            self.onTap = onTap
        }

        /// Full screen: the web view fills its space and scrolls the page itself.
        var fills: Bool { height == nil }
        var tappable: Bool { onTap != nil }

        /// A tap on the widget area in the chat opens the card's full-screen sheet; scrolling and the page's own
        /// gestures are recognised alongside it.
        @objc func tapped() { onTap?() }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        func load(_ address: URL, in view: WKWebView) {
            self.view = view
            guard loaded != address else { return }
            loaded = address
            view.load(URLRequest(url: address))
        }

        /// A height the page posted: its content's, already in points (the script applies the page's visual scale).
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == Self.heightMessage, message.frameInfo.isMainFrame,
                  let number = message.body as? NSNumber else { return }
            let content = CGFloat(truncating: number)
            Task { @MainActor in self.resized(content) }
        }

        @MainActor private func resized(_ content: CGFloat) {
            guard content > 0, let height else { return }
            let next = min(max(content, 80), Self.cardCap)
            if let scroll = view?.scrollView {
                // A page taller than the cap keeps its own scroll: none of it is clipped or out of reach.
                if content > Self.cardCap {
                    scroll.isScrollEnabled = true
                } else {
                    scroll.setContentOffset(.zero, animated: false)
                    scroll.isScrollEnabled = false
                }
            }
            if abs(next - height.wrappedValue) > 0.5 { height.wrappedValue = next }
        }

        /// Whether two addresses name the same resource: scheme, host, port, path and query equal. `URL ==` is not
        /// enough here: the address built from the plugin's relative path keeps the Pi as its base URL, while WebKit's
        /// request URL is absolute without one, and Foundation counts the two unequal (the first load was cancelled).
        static func sameAddress(_ a: URL, _ b: URL?) -> Bool {
            guard let b,
                  let ac = URLComponents(url: a.absoluteURL, resolvingAgainstBaseURL: true),
                  let bc = URLComponents(url: b.absoluteURL, resolvingAgainstBaseURL: true) else { return false }
            func port(_ c: URLComponents) -> Int? {
                if let p = c.port { return p }
                switch c.scheme?.lowercased() {
                case "https": return 443
                case "http": return 80
                default: return nil
                }
            }
            return ac.scheme?.lowercased() == bc.scheme?.lowercased()
                && ac.host?.lowercased() == bc.host?.lowercased()
                && port(ac) == port(bc)
                && ac.percentEncodedPath == bc.percentEncodedPath
                && ac.percentEncodedQuery == bc.percentEncodedQuery
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // The frame stays on the one address its token was signed for: nothing it points at is followed here.
            guard let url = action.request.url, Self.sameAddress(url, loaded) else { return .cancel }
            return .allow
        }

        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            failed(error)
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            failed(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            // The frame's process went away (its memory, a crash): its one-time address is spent, so the card asks
            // for a fresh one on reload rather than loading the same address again.
            show("The widget stopped. Tap reload to open it again.")
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            guard response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 else {
                return .allow
            }
            // The frame route answers a spent or expired one-time token with 403: its body is not the widget, and
            // showing it would hide why nothing loaded.
            if http.statusCode == 403 {
                show("The widget’s link has expired or was refused. Tap reload for a fresh one.")
            } else {
                show("The widget could not be loaded (HTTP \(http.statusCode)).")
            }
            return .cancel
        }

        @MainActor private func failed(_ error: any Error) {
            let error = error as NSError
            // A navigation the policy turned away is not a failure to show.
            guard !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled) else { return }
            show(error.localizedDescription)
        }

        /// Shows `message` once: a clearer reason already set (a 403, a spent token) is not overwritten by a cancel.
        @MainActor private func show(_ message: String) {
            guard failure.wrappedValue == nil else { return }
            failure.wrappedValue = message
        }
    }
}

/// A widget full screen: its own header (name, version, errors, reload, Done) over the frame, which fills the rest
/// and scrolls its page. Opening it asks for a fresh one-time address; reload does too.
private struct WidgetSheet: View {
    let widget: String
    let name: String
    let version: Int?
    let session: String
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address: URL?
    @State private var shown: Int?
    @State private var newest: Int?
    @State private var errors = 0
    @State private var failure: String?
    @State private var loads = 0

    private var shownVersion: Int { shown ?? version ?? 1 }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let failure {
                ScrollView {
                    Notice(text: failure).padding(16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if let address {
                WidgetWebView(address: address, mode: .full, failure: $failure)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(.systemBackground))
        .task(id: loads) { await load() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.grid.2x2")
                .font(.pi(.subheadline))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.pi(.subheadline).weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("Version \(shownVersion)")
                    if errors > 0, newest == nil || newest == shownVersion {
                        Label("\(errors)", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .accessibilityLabel(errors == 1 ? "1 error" : "\(errors) errors")
                    }
                }
                .font(.pi(.caption))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button { loads += 1 } label: {
                Image(systemName: "arrow.clockwise").font(.pi(.footnote))
                    .frame(width: 32, height: 32)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Reload widget")
            Button("Done") { dismiss() }
                .font(.pi(.body).weight(.medium))
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
    }

    /// A fresh one-time address on every open and every reload.
    private func load() async {
        guard !widget.isEmpty else {
            failure = "This widget’s send doesn’t say which widget it came from."
            return
        }
        failure = nil
        address = nil
        do {
            // The version the send came from is the one the card shows; the sheet opens that same version.
            let frame = try await loadWidgetFrame(client: model.client, widget: widget, session: session, version: version)
            shown = frame.version
            if let newestVersion = frame.newest { newest = newestVersion }
            if let reported = frame.errors { errors = reported }
            address = frame.address
        } catch is CancellationError {
            return
        } catch let error as URLError where error.code == .cancelled {
            return
        } catch {
            failure = error.localizedDescription
        }
    }
}
