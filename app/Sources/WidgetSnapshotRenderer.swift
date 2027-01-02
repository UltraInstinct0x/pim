import SwiftUI
import UIKit
import WebKit

/// Renders each HTML session widget (snapshot mode) to PNGs in the App Group for the Home Screen families, in the
/// foreground only, from the widget's signed one-time host page in an offscreen, non-persistent WKWebView.
///
/// The app never handles the widget's HTML itself: it loads the same signed host page the in-app widget card loads
/// (WidgetCard) at the family's design size (170×170, 360×170, 360×380 pt), at 3x; the web view has none of the
/// person's sign-in and keeps nothing between loads (non-persistent store), may load only that page and the widgets
/// plugin's frame on this Pi, and answers only the host bridge's read-only state request through the app's own client
/// — `send` and `change` are refused, so a snapshot can never change anything. After load, the widget frame's paint
/// and its state, plus a short settle, it captures the page and writes the PNG with the source's version and revision.
@MainActor final class WidgetSnapshotRenderer {
    static let shared = WidgetSnapshotRenderer()

    /// The most sources one batch takes at a time; the rest wait for the next loop turn. Keeps the queue small.
    static let batch = 8
    /// How long to wait after the widget frame has painted with its state before capturing (images, late layout).
    static let settle: Duration = .milliseconds(450)
    /// How long one page may take to load, paint and get its state before the capture is abandoned.
    static let timeout: Duration = .seconds(12)

    let store: WidgetSnapshotStore

    private struct Pending {
        let source: WidgetSource
        let client: PiClient
    }

    private var pending: [String: Pending] = [:]
    /// The hosts whose catalogs are live; a signed-out host leaves this set and in-flight captures for it never write.
    private var hosts: Set<String> = []
    private var worker: Task<Void, Never>?
    private var workerID = UUID()

    init(store: WidgetSnapshotStore = .shared) {
        self.store = store
    }

    /// Queues every source needing fresh snapshots (snapshot mode, a supported family missing or stale) for its host's
    /// client, and starts the worker when idle. Only in the foreground: leaving the app cancels the pass.
    func update(sources: [WidgetSource], client: PiClient) {
        guard UIApplication.shared.applicationState == .active else { return }
        let host = client.account.id
        hosts.insert(host)
        for source in sources where source.host == host && source.usesSnapshot
            && !store.familiesToRender(source).isEmpty {
            pending[source.key] = Pending(source: source, client: client)
        }
        start()
    }

    /// Cancels the pass and forgets what was queued (leaving the foreground).
    func cancel() {
        pending = [:]
        worker?.cancel()
        worker = nil
        workerID = UUID()
    }

    /// Forgets one host (signing out): its queued and in-flight captures no longer write.
    func cancel(host: String) {
        hosts.remove(host)
        for key in Array(pending.keys) where key.hasPrefix(host + "/") {
            pending.removeValue(forKey: key)
        }
    }

    private func start() {
        guard worker == nil, !pending.isEmpty else { return }
        let id = UUID()
        workerID = id
        worker = Task { [weak self] in
            await self?.runLoop(id: id)
            guard let self else { return }
            if self.workerID == id {
                self.worker = nil
                if !self.pending.isEmpty { self.start() }
            }
        }
    }

    private func runLoop(id: UUID) async {
        while !Task.isCancelled, workerID == id, !pending.isEmpty {
            let keys = Array(pending.keys.prefix(Self.batch))
            let batch = keys.compactMap { pending.removeValue(forKey: $0) }
            for item in batch {
                if Task.isCancelled || workerID != id { return }
                await capture(item.source, client: item.client)
            }
        }
    }

    private func capture(_ source: WidgetSource, client: PiClient) async {
        guard hosts.contains(source.host), UIApplication.shared.applicationState == .active,
              !Task.isCancelled else { return }
        for family in store.familiesToRender(source) {
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active,
                  hosts.contains(source.host) else { return }
            guard let size = WidgetSnapshotRules.size(for: family) else { continue }
            // A fresh signed host page address per capture: it opens once and lasts a minute. An older plugin
            // without the host page route (or an offline moment) keeps the Genui fallback until a later pass.
            let frame: WidgetFrame
            do {
                frame = try await client.widgetView(source.id, in: source.session, version: source.version)
            } catch {
                continue
            }
            guard let address = URL(string: frame.url, relativeTo: client.account.origin),
                  WidgetCardRules.onSamePi(address, client.account.origin),
                  frame.version == source.version else { continue }
            // The fragment is client-side only: the signed URL's path and one-time token are untouched, and the host
            // page passes it on to the widget's frame so its HTML can switch to the full-bleed snapshot stylesheet.
            let snapshotAddress = WidgetSnapshotRules.snapshotAddress(address)
            guard !Task.isCancelled, hosts.contains(source.host),
                  UIApplication.shared.applicationState == .active else { return }
            do {
                guard let page = SnapshotCapture(
                    address: snapshotAddress, size: size, source: source, client: client
                ) else { continue }
                let image = try await page.snapshot(settle: Self.settle, timeout: Self.timeout)
                guard let png = Self.png(from: image, size: size), WidgetSnapshotStore.validPNG(png) else { continue }
                guard !Task.isCancelled, hosts.contains(source.host),
                      UIApplication.shared.applicationState == .active else { return }
                store.save(png: png, key: source.key, family: family, version: source.version, revision: source.revision)
            } catch is CancellationError {
                return
            } catch {
                // A page that didn't settle in time or whose frame failed: keep the Genui fallback, retry later.
                continue
            }
        }
    }

    /// The captured page redrawn at the exact 3x pixel size of `size` (opaque white behind it: a browser's canvas),
    /// so the PNG is 510×510, 1080×510 or 1080×1140 whatever the device's screen scale.
    private static func png(from image: UIImage, size: CGSize) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = WidgetSnapshotRules.pixelScale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let scaled = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return scaled.pngData()
    }
}

/// One capture: a non-persistent WKWebView showing the widget's signed host page at the family's size, placed off the
/// screen behind the app's own content while the app is active. It answers the host bridge's read-only state request
/// through the app's client and refuses `send`/`change`; navigation stays on the signed host page and the widgets
/// plugin's frame route on the same Pi.
@MainActor private final class SnapshotCapture: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    enum Failure: Error {
        case timeout
        case notReady
        case snapshotFailed
        case http(Int)
    }

    private let address: URL
    private let source: WidgetSource
    private let client: PiClient
    private let webView: WKWebView

    private var readyWaiter: CheckedContinuation<Void, Error>?
    private var started = false
    private var ready = false
    private var failed = false
    private var mainLoaded = false
    private var painted = false
    private var sawState = false
    private var statePending = 0
    private var stateDone = false
    private var cleanedUp = false

    init?(address: URL, size: CGSize, source: WidgetSource, client: PiClient) {
        guard let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first,
              let root = window.rootViewController?.view else { return nil }
        self.address = address
        self.source = source
        self.client = client
        let configuration = WKWebViewConfiguration()
        // In memory alone and empty: a snapshot keeps nothing between captures, and none of Pi's page is here.
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.userContentController.addUserScript(Self.viewport)
        configuration.userContentController.addUserScript(Self.framePainted)
        let view = WKWebView(frame: CGRect(x: -(size.width + 20), y: -(size.height + 20), width: size.width, height: size.height), configuration: configuration)
        // Opaque white, as a browser's page: a widget's HTML assumes the default page canvas.
        view.isOpaque = true
        view.backgroundColor = .white
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.isUserInteractionEnabled = false
        self.webView = view
        super.init()
        view.navigationDelegate = self
        configuration.userContentController.add(self, name: "piWidget")
        configuration.userContentController.add(self, name: "piSnapshot")
        root.insertSubview(view, at: 0)
    }

    /// Waits for the page, its widget frame's paint and its state, sleeps `settle`, then takes the snapshot image.
    /// On any failure the web view is torn down and nothing is returned (the Genui fallback stays).
    func snapshot(settle: Duration, timeout: Duration) async throws -> UIImage {
        let timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.fail(Failure.timeout)
        }
        defer { timer.cancel() }
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    if ready {
                        continuation.resume()
                        return
                    }
                    if failed {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    readyWaiter = continuation
                    if !started {
                        started = true
                        webView.load(URLRequest(url: address))
                    }
                }
            } onCancel: {
                Task { @MainActor in self.fail(CancellationError()) }
            }
        } catch {
            cleanup()
            throw error
        }
        try? await Task.sleep(for: settle)
        if Task.isCancelled {
            cleanup()
            throw CancellationError()
        }
        do {
            let image = try await takeSnapshot()
            cleanup()
            return image
        } catch {
            cleanup()
            throw error
        }
    }

    private func takeSnapshot() async throws -> UIImage {
        let configuration = WKSnapshotConfiguration()
        configuration.rect = webView.bounds
        configuration.snapshotWidth = NSNumber(value: Double(webView.bounds.width))
        configuration.afterScreenUpdates = true
        return try await withCheckedThrowingContinuation { continuation in
            webView.takeSnapshot(with: configuration) { image, error in
                if let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: error ?? Failure.snapshotFailed)
                }
            }
        }
    }

    private func cleanup() {
        guard !cleanedUp else { return }
        cleanedUp = true
        webView.navigationDelegate = nil
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "piWidget")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "piSnapshot")
        webView.removeFromSuperview()
    }

    private func checkReady() {
        guard !ready, !failed, mainLoaded, painted, stateDone, statePending == 0 else { return }
        ready = true
        readyWaiter?.resume()
        readyWaiter = nil
    }

    private func fail(_ error: Error) {
        guard !ready, !failed else { return }
        failed = true
        readyWaiter?.resume(throwing: error)
        readyWaiter = nil
    }

    // MARK: navigation

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if action.targetFrame?.isMainFrame ?? true {
            return WidgetCardRules.sameAddress(url, address) ? .allow : .cancel
        }
        // A frame's initial empty document before its route loads is fine; anything else must be the widgets route.
        if url.absoluteString == "about:blank" { return .allow }
        return WidgetCardRules.isFrameAddress(url, like: address) ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
            fail(Failure.http(http.statusCode))
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        mainLoaded = true
        checkReady()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        failedNavigation(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        failedNavigation(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        fail(Failure.notReady)
    }

    private func failedNavigation(_ error: any Error) {
        let error = error as NSError
        guard !cleanedUp, !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled) else { return }
        fail(error)
    }

    // MARK: the host page's bridge

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "piSnapshot" {
            // The widget frame's own paint script (never the main frame): the frame loaded and its fonts are ready.
            guard !message.frameInfo.isMainFrame,
                  let body = message.body as? [String: Any],
                  body["kind"] as? String == "painted", !painted else { return }
            painted = true
            checkReady()
            return
        }
        guard message.name == "piWidget", message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any],
              let kind = body["kind"] as? String,
              let request = body["request"] as? String,
              !request.isEmpty, request.count <= 100 else { return }
        switch kind {
        case "state":
            // Read-only: the widget's state is answered as the person, through the app's own client, then settled
            // into the host page, which hands it to the frame.
            sawState = true
            statePending += 1
            Task { @MainActor in
                do {
                    let json = try await client.widgetStateJSON(source.id, in: source.session)
                    guard let js = Self.jsJSON(json) else {
                        Self.settle(request, ok: false, payload: Self.jsLiteral(["error": "The widget's state wasn't valid."]), in: webView)
                        self.fail(Failure.notReady)
                        return
                    }
                    Self.settle(request, ok: true, payload: js, in: webView)
                    self.statePending -= 1
                    if self.statePending == 0 && self.sawState {
                        self.stateDone = true
                        self.checkReady()
                    }
                } catch {
                    // No state, no trustworthy picture: keep the Genui fallback instead of capturing a blank frame.
                    Self.settle(request, ok: false, payload: Self.jsLiteral(["error": error.localizedDescription]), in: webView)
                    self.fail(error)
                }
            }
        case "send", "change":
            // A snapshot never sends or changes anything.
            Self.settle(request, ok: false, payload: Self.jsLiteral(["error": "Snapshots are read-only."]), in: webView)
        default:
            return
        }
    }

    private static func settle(_ request: String, ok: Bool, payload: String?, in view: WKWebView) {
        let call = "window.piHost && window.piHost.settle(\(jsLiteral(request)), \(ok), \(payload ?? "null"))"
        view.evaluateJavaScript(call, completionHandler: nil)
    }

    private static func jsLiteral(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
              let text = String(data: data, encoding: .utf8) else { return "null" }
        return jsSafe(text)
    }

    private static func jsJSON(_ text: String) -> String? {
        guard (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil else { return nil }
        return jsSafe(text)
    }

    private static func jsSafe(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    // MARK: injected scripts

    /// Gives a page that names no viewport the widget's own width: without it iOS lays a frame out in a 980 CSS pixel
    /// layout viewport and scales it down, and the widget would not be drawn at its design size. A page that has a
    /// viewport meta of its own keeps it. Runs in every frame (host page and widget frame).
    private static let viewport = WKUserScript(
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
        forMainFrameOnly: false
    )

    /// In the widget's own frame (never the host page): says once the frame has loaded, its fonts are ready and two
    /// frames have been painted. A fallback timer says so after 1.5 seconds whatever happens.
    private static let framePainted = WKUserScript(
        source: """
            (() => {
              if (window === window.top) return;
              const tell = () => { try { window.webkit.messageHandlers.piSnapshot.postMessage({ kind: "painted" }); } catch {} };
              let sent = false;
              const finish = () => {
                if (sent) return;
                sent = true;
                requestAnimationFrame(() => requestAnimationFrame(tell));
              };
              const go = () => {
                if (document.fonts && document.fonts.ready) document.fonts.ready.then(finish, finish); else finish();
                addEventListener("load", finish);
                setTimeout(finish, 1500);
              };
              if (document.readyState === "loading") addEventListener("DOMContentLoaded", go); else go();
            })();
            """,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: false
    )
}
