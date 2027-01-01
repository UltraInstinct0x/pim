import Foundation
import Observation
import OSLog
import SwiftUI
import UIKit
import WebKit

/// On-screen and system-log diagnostics for this test branch: every step of one widget card.
@MainActor @Observable final class WidgetDiag {
    var lines: [String] = []
    var shot: UIImage?
    private let logger = Logger(subsystem: "dev.pim.roam", category: "widget-card")

    func log(_ text: String) {
        let line = String(text.prefix(120))
        lines.append(line)
        if lines.count > 26 { lines.removeFirst(lines.count - 26) }
        logger.notice("\(line, privacy: .public)")
    }

    /// Logs a long line in pieces, each complete in the log and on screen.
    func logLong(_ text: String) {
        var rest = text[...]
        while !rest.isEmpty {
            let piece = rest.prefix(115)
            log(String(piece))
            rest = rest.dropFirst(piece.count)
        }
    }

    func clear() {
        lines.removeAll()
        shot = nil
    }
}

/// A URL without its one-time token: scheme, host, path and the query's length.
private func widgetSafeURL(_ url: URL?) -> String {
    guard let url else { return "nil" }
    let u = url.absoluteURL
    return "\(u.scheme ?? "-")://\(u.host() ?? "-")\(u.port.map { ":\($0)" } ?? "")\(u.path())?q=\(u.query()?.count ?? 0)"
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
    /// On-screen diagnostics (this branch only).
    @State private var diag = WidgetDiag()

    private var widget: String { item.widget ?? "" }
    private var shown: Int { version ?? item.version ?? 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            strip
            Divider()
            DiagnosticsPanel(diag: diag, height: height)
            // The failure comes first: a web view that failed keeps its address, and its notice must replace it.
            if let failure {
                Notice(text: failure).padding(14)
            } else if let address {
                WidgetWebView(address: address, height: $height, failure: $failure, diag: diag,
                               client: model.client, widget: widget, session: session, version: item.version)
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
        diag.clear()
        diag.log("card widget=\(widget.prefix(8)) v=\(item.version.map(String.init) ?? "nil") sess=\(session.prefix(8)) origin=\(model.client.account.origin.absoluteString)")
        do {
            // The version the send came from is the one its value belongs to: the card asks for it, not the newest.
            let frame = try await model.client.widgetFrame(widget, in: session, version: item.version)
            guard let url = URL(string: frame.url, relativeTo: model.client.account.origin),
                  Self.onSamePi(url, model.client.account.origin) else {
                throw PiError.refused("The widget’s address isn’t this Pi.")
            }
            diag.log("frame rawLen=\(frame.url.count) resolved=\(widgetSafeURL(url)) base=\(url.baseURL?.absoluteString ?? "nil") samePi=\(Self.onSamePi(url, model.client.account.origin))")
            version = frame.version
            if let newestVersion = frame.newestVersion, let reported = frame.errors {
                newest = newestVersion
                errors = reported
            } else if let list = try? await model.client.widgets(in: session), let row = list.first(where: { $0.id == widget }) {
                // An older plugin sends only the address: the session's list is where its errors are.
                newest = row.version
                errors = row.errors
            }
            address = url
            diag.log("address set")
        } catch is CancellationError {
            diag.log("frame request cancelled")
            return
        } catch let error as URLError where error.code == .cancelled {
            diag.log("frame request URLError.cancelled")
            return
        } catch {
            diag.log("frame error \(error.localizedDescription)")
            failure = error.localizedDescription
        }
    }

    /// Whether `url` is on `origin` (the same scheme, host and port): the sign-in token in its query goes nowhere else.
    private static func onSamePi(_ url: URL, _ origin: URL) -> Bool {
        url.scheme == origin.scheme && url.host() == origin.host() && url.port == origin.port
    }
}

/// The diagnostics panel of this test branch: newest lines first, with the latest snapshot of the web view.
private struct DiagnosticsPanel: View {
    let diag: WidgetDiag
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("WIDGET DIAG · h=\(Int(height)) · \(diag.lines.count) lines")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                Spacer(minLength: 4)
                Button("Copy") { UIPasteboard.general.string = diag.lines.joined(separator: "\n") }
                    .font(.system(size: 10, design: .monospaced))
            }
            if let shot = diag.shot {
                Image(uiImage: shot)
                    .resizable()
                    .interpolation(.none)
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 70, alignment: .leading)
                    .border(.black.opacity(0.25))
            }
            ScrollView {
                Text(diag.lines.reversed().joined(separator: "\n"))
                    .font(.system(size: 7.5, design: .monospaced))
                    .foregroundStyle(.black)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: 170)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.94))
    }
}

/// The widget's frame in a web view of its own: it keeps nothing between loads, has none of Pi's page, and takes the
/// height its page lays out at, so the transcript scrolls and not the frame.
private struct WidgetWebView: UIViewRepresentable {
    let address: URL
    @Binding var height: CGFloat
    @Binding var failure: String?
    let diag: WidgetDiag
    let client: PiClient
    let widget: String
    let session: String
    let version: Int?

    func makeCoordinator() -> Coordinator {
        Coordinator(height: $height, failure: $failure, diag: diag, client: client,
                    widget: widget, session: session, version: version)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // In memory alone and empty: the frame keeps nothing, and nothing of Pi's page is here for it to see.
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        // The page's own height comes to the card as a message from the script below: a widget grows and shrinks as it
        // draws, and the web view's scroll view does not report its page's height here (it scales it with its layout).
        configuration.userContentController.add(context.coordinator, name: Coordinator.heightMessage)
        configuration.userContentController.add(context.coordinator, name: Coordinator.diagMessage)
        configuration.userContentController.addUserScript(Coordinator.probe)
        configuration.userContentController.addUserScript(Coordinator.viewport)
        configuration.userContentController.addUserScript(Coordinator.measure)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        // Opaque white, as a browser's page: a widget's HTML assumes the default page canvas (it sets no background of
        // its own), and a non-opaque, clear web view drew nothing at all of the frame — its page stayed blank.
        view.isOpaque = true
        view.backgroundColor = .white
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.log("makeUIView dark=\(view.traitCollection.userInterfaceStyle.rawValue) bounds=\(view.bounds.size) scale=\(view.traitCollection.displayScale)")
        context.coordinator.load(address, in: view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.load(address, in: view)
    }

    /// The page is gone with the view: its height messages have no one left to reach.
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.heightMessage)
        view.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.diagMessage)
        coordinator.log("dismantle")
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        /// The script message the page posts its height in.
        static let heightMessage = "pimWidgetHeight"
        /// The script message the injected diagnostics post in (this test branch only).
        static let diagMessage = "pimWidgetDiag"

        /// Runs at document start: says whether scripts and the message handlers exist in the frame's world, and
        /// reports DOM readiness, errors and console errors.
        static let probe = WKUserScript(
            source: """
                (() => {
                  const post = (m) => { try { window.webkit.messageHandlers.\(diagMessage).postMessage(String(m)); } catch {} };
                  post("js start ready=" + document.readyState + " url=" + location.href.split("?")[0] + " origin=" + location.origin + " mh=" + !!(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(heightMessage)) + " pi=" + typeof window.pi);
                  addEventListener("error", (e) => post("js error " + (e.message || e.error) + " @" + String(e.filename || "").split("/").pop() + ":" + e.lineno + ":" + e.colno));
                  addEventListener("unhandledrejection", (e) => post("js reject " + (e.reason && (e.reason.stack || e.reason.message) || e.reason)));
                  const ce = console.error;
                  console.error = (...a) => { try { post("js console " + a.map(String).join(" ").slice(0, 120)); } catch {} try { ce.apply(console, a); } catch {} };
                  const done = () => post("js dom " + document.readyState + " text=" + JSON.stringify((document.body && document.body.innerText || "").slice(0, 50)) + " rect=" + (document.body ? Math.round(document.body.getBoundingClientRect().width) + "x" + Math.round(document.body.getBoundingClientRect().height) : "-"));
                  if (document.readyState === "loading") addEventListener("DOMContentLoaded", done); else done();
                  addEventListener("load", done);
                })();
                """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )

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
                    try { window.webkit.messageHandlers.\(diagMessage).postMessage("measure h=" + height + " top=" + Math.round(top) + " bottom=" + Math.round(bottom) + " scale=" + (Math.round(scale * 100) / 100) + " width=" + innerWidth + " height=" + innerHeight); } catch {}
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

        private let height: Binding<CGFloat>
        private let failure: Binding<String?>
        private let diag: WidgetDiag
        private let client: PiClient
        private let widget: String
        private let session: String
        private let version: Int?
        /// The address the view holds now: a new one (a reload's fresh token) loads, the same one is left alone.
        private var loaded: URL?
        /// The view whose page is measured, to let a page taller than the card's cap scroll inside it.
        private weak var view: WKWebView?
        private var stage = "frame"
        private var didSelfTest = false
        private var snapshotDone = false
        private var lastInk: Double?
        private var domText = ""

        init(height: Binding<CGFloat>, failure: Binding<String?>, diag: WidgetDiag, client: PiClient,
             widget: String, session: String, version: Int?) {
            self.height = height
            self.failure = failure
            self.diag = diag
            self.client = client
            self.widget = widget
            self.session = session
            self.version = version
        }

        @MainActor func log(_ text: String) { diag.log(text) }

        func load(_ address: URL, in view: WKWebView) {
            self.view = view
            guard loaded != address else { return }
            log("load \(widgetSafeURL(address)) base=\(address.baseURL?.absoluteString ?? "nil") bounds=\(Int(view.bounds.width))x\(Int(view.bounds.height)) win=\(view.window != nil)")
            loaded = address
            view.load(URLRequest(url: address))
        }

        /// A height the page posted: its content's, already in points (the script applies the page's visual scale).
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == Self.diagMessage {
                let body = String(describing: message.body)
                log("msg main=\(message.frameInfo.isMainFrame) \(body)")
                return
            }
            guard message.name == Self.heightMessage else { return }
            guard let number = message.body as? NSNumber else {
                log("height bad type main=\(message.frameInfo.isMainFrame) \(message.body)")
                return
            }
            let content = CGFloat(truncating: number)
            log("height main=\(message.frameInfo.isMainFrame) \(Int(content))")
            Task { @MainActor in self.resized(content) }
        }

        @MainActor private func resized(_ content: CGFloat) {
            guard content > 0 else { return }
            let cap: CGFloat = 2400
            let next = min(max(content, 80), cap)
            // A page taller than the cap keeps its own scroll: none of it is out of reach.
            view?.scrollView.isScrollEnabled = content > cap
            if abs(next - height.wrappedValue) > 0.5 {
                height.wrappedValue = next
                log("card height \(Int(next)) raw=\(Int(content))")
            }
        }

        /// Whether two addresses name the same resource (scheme, host, port, path and query equal), whatever
        /// Foundation base URL each was parsed with.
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
            let url = action.request.url
            let exact = url == loaded
            let same = Self.sameAddress(url ?? URL(string: "about:blank")!, loaded)
            let blank = url?.absoluteString == "about:blank"
            log("action exact=\(exact) norm=\(same) blank=\(blank) main=\(action.targetFrame?.isMainFrame ?? false) url=\(widgetSafeURL(url))")
            // The frame stays on the one address its token was signed for: nothing it points at is followed here.
            // `exact` failed only because a relative URL carries its base; the components are what count.
            guard blank || exact || same else { return .cancel }
            return .allow
        }

        func webView(_ view: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            log("didStartProvisional")
        }

        func webView(_ view: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
            log("redirect \(widgetSafeURL(view.url))")
        }

        func webView(_ view: WKWebView, didCommit navigation: WKNavigation!) {
            log("didCommit url=\(widgetSafeURL(view.url))")
        }

        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
            log("didFinish stage=\(stage) url=\(widgetSafeURL(view.url)) bounds=\(Int(view.bounds.width))x\(Int(view.bounds.height)) win=\(view.window != nil) scroll=\(Int(view.scrollView.contentSize.width))x\(Int(view.scrollView.contentSize.height)) off=\(Int(view.scrollView.contentOffset.y)) topInset=\(Int(view.scrollView.adjustedContentInset.top))")
            guard stage == "frame" else {
                inspect(view, stage: stage)
                return
            }
            inspect(view, stage: "finish")
            Task { @MainActor [weak self, weak view] in
                try? await Task.sleep(for: .seconds(2.5))
                guard let self, let view, self.stage == "frame" else { return }
                self.inspect(view, stage: "later")
                if !self.didSelfTest, self.shouldSelfTest() { self.selfTest(in: view) }
            }
        }

        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            let e = error as NSError
            log("didFail \(e.domain) \(e.code) \(e.localizedDescription)")
            failed(error)
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            let e = error as NSError
            log("didFailProvisional \(e.domain) \(e.code) \(e.localizedDescription)")
            failed(error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            // The frame's process went away (its memory, a crash): its one-time address is spent, so the card asks
            // for a fresh one on reload rather than loading the same address again.
            log("webContentProcessDidTerminate")
            show("The widget stopped. Tap reload to open it again.")
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            let http = response.response as? HTTPURLResponse
            let status = http?.statusCode ?? -1
            if response.isForMainFrame {
                let csp = http?.value(forHTTPHeaderField: "Content-Security-Policy") ?? "-"
                let xfo = http?.value(forHTTPHeaderField: "X-Frame-Options") ?? "-"
                log("response \(status) mime=\(response.response.mimeType ?? "-") url=\(widgetSafeURL(response.response.url)) xfo=\(xfo) csp=\(csp.prefix(30))")
            }
            guard response.isForMainFrame, status >= 400 else { return .allow }
            // The frame route answers a spent or expired one-time token with 403: its body is not the widget, and
            // showing it would hide why nothing loaded.
            if status == 403 {
                show("The widget’s link has expired or was refused. Tap reload for a fresh one.")
            } else {
                show("The widget could not be loaded (HTTP \(status)).")
            }
            return .cancel
        }

        /// What the page's DOM says and what the web view paints (a snapshot's non-white share), plus a thumbnail.
        @MainActor private func inspect(_ view: WKWebView, stage: String) {
            let js = """
                (() => {
                  const b = document.body, r = b ? b.getBoundingClientRect() : null, cs = b ? getComputedStyle(b) : null;
                  const m = document.querySelector('meta[name="viewport" i]');
                  return JSON.stringify({
                    ready: document.readyState,
                    text: b ? (b.innerText || "").replace(/\\s+/g, " ").slice(0, 70) : null,
                    rect: r ? [Math.round(r.left), Math.round(r.top), Math.round(r.width), Math.round(r.height)] : null,
                    inner: [innerWidth, innerHeight],
                    vv: window.visualViewport ? [Math.round(visualViewport.width), Math.round(visualViewport.height), Math.round(visualViewport.scale * 100) / 100] : null,
                    dpr: devicePixelRatio,
                    meta: m ? m.content : null,
                    color: cs ? cs.color : null, bg: cs ? cs.backgroundColor : null,
                    kids: b ? b.children.length : -1, pi: typeof window.pi,
                    mh: !!(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pimWidgetHeight),
                    sheets: document.styleSheets.length
                  });
                })()
                """
            view.evaluateJavaScript(js) { value, error in
                let text = (value as? String) ?? "err=\(error?.localizedDescription ?? "nil")"
                let bodyText: String? = {
                    guard let s = value as? String, let data = s.data(using: .utf8),
                          let parsed = try? JSONSerialization.jsonObject(with: data),
                          let obj = parsed as? [String: Any] else { return nil }
                    return obj["text"] as? String
                }()
                MainActor.assumeIsolated {
                    if let bodyText { self.domText = bodyText }
                    self.diag.logLong("dom[\(stage)] \(text)")
                }
            }
            let shot = WKSnapshotConfiguration()
            shot.rect = view.bounds
            view.takeSnapshot(with: shot) { image, error in
                let ink = image.map { Self.inkFraction($0) }
                let size = image.map { "\(Int($0.size.width))x\(Int($0.size.height))" } ?? "-"
                let failed = error?.localizedDescription
                MainActor.assumeIsolated {
                    self.snapshotDone = true
                    if let ink { self.lastInk = ink }
                    if let image { self.diag.shot = image }
                    if let ink {
                        self.log("shot[\(stage)] ink=\(String(format: "%.3f", ink)) \(size)")
                    } else {
                        self.log("shot[\(stage)] err \(failed ?? "nil")")
                    }
                }
            }
        }

        /// The share of a snapshot's pixels that are not near white.
        nonisolated static func inkFraction(_ image: UIImage) -> Double {
            guard let cg = image.cgImage else { return 0 }
            let w = 40, h = max(1, min(40, Int(Double(w) * Double(cg.height) / Double(max(1, cg.width)))))
            var pixels = [UInt8](repeating: 0, count: w * h * 4)
            guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
            ctx.interpolationQuality = .low
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            var ink = 0
            for i in stride(from: 0, to: pixels.count, by: 4) {
                if Int(pixels[i]) < 230 || Int(pixels[i + 1]) < 230 || Int(pixels[i + 2]) < 230 { ink += 1 }
            }
            return Double(ink) / Double(w * h)
        }

        @MainActor private func shouldSelfTest() -> Bool {
            if domText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
            if snapshotDone { return (lastInk ?? 0) < 0.002 }
            return false
        }

        /// A blank card runs two more loads in the same web view: a local coloured page (does the web view paint
        /// anything at all?), then the widget's HTML fetched outside the web view (does the page paint without the
        /// frame's CSP?).
        @MainActor private func selfTest(in view: WKWebView) {
            guard !didSelfTest else { return }
            didSelfTest = true
            log("=== selfTest blank dom=\(domText.count) ink=\(lastInk.map { String(format: "%.3f", $0) } ?? "nil") ===")
            stage = "testLocal"
            view.loadHTMLString("<!doctype html><html><body style='margin:0;padding:12px;background:#b00020;color:#fff;font:28px -apple-system'><h1>PIM TEST</h1><p>local webview</p></body></html>", baseURL: nil)
            Task { @MainActor [weak self, weak view] in
                try? await Task.sleep(for: .seconds(1.2))
                guard let self, let view else { return }
                self.inspect(view, stage: "testLocal")
                self.fetchAndRender(view)
            }
        }

        @MainActor private func fetchAndRender(_ view: WKWebView) {
            let widget = self.widget, session = self.session, version = self.version
            Task { @MainActor [weak self, weak view] in
                guard let self, let view else { return }
                do {
                    let frame = try await self.client.widgetFrame(widget, in: session, version: version)
                    guard let url = URL(string: frame.url, relativeTo: self.client.account.origin) else {
                        self.log("fetch bad url")
                        return
                    }
                    let config = URLSessionConfiguration.ephemeral
                    config.httpCookieStorage = nil
                    config.urlCredentialStorage = nil
                    config.urlCache = nil
                    let (data, response) = try await URLSession(configuration: config).data(from: url)
                    let http = response as? HTTPURLResponse
                    let csp = http?.value(forHTTPHeaderField: "Content-Security-Policy") ?? "-"
                    let html = String(data: data, encoding: .utf8) ?? ""
                    self.log("fetch status=\(http?.statusCode ?? -1) len=\(data.count) mime=\(response.mimeType ?? "-") csp=\(csp.prefix(40))")
                    self.stage = "testRaw"
                    view.loadHTMLString(html, baseURL: self.client.account.origin)
                    Task { @MainActor [weak self, weak view] in
                        try? await Task.sleep(for: .seconds(1.6))
                        guard let self, let view else { return }
                        self.inspect(view, stage: "testRaw")
                    }
                } catch {
                    self.log("fetch err \(error.localizedDescription)")
                }
            }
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
