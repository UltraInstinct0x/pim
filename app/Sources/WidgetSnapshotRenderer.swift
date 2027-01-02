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
    /// How long the whole capture may take — load, paint, get its state, settle, probe for a countdown, take the
    /// full snapshot and (when a countdown is found) hide its digits and take the masked snapshot — before it is
    /// abandoned. The page can stop answering at any step, so the deadline covers every wait, not just the load.
    static let timeout: Duration = .seconds(16)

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
                let captured = try await page.capture(settle: Self.settle, timeout: Self.timeout)
                guard let png = Self.png(from: captured.image, size: size), WidgetSnapshotStore.validPNG(png) else { continue }
                // A lifted countdown is kept only when the hidden-digits capture changed the artwork solely inside
                // the timer's box; otherwise the full snapshot stays and the widget draws no overlay.
                var overlay: WidgetTimerOverlay?
                var masked: Data?
                if let candidate = captured.overlay, let maskedImage = captured.maskedImage,
                   let maskedPNG = Self.png(from: maskedImage, size: size), WidgetSnapshotStore.validPNG(maskedPNG),
                   WidgetTimerMaskAudit.localized(
                       basePNG: png, maskedPNG: maskedPNG, canvas: size,
                       rect: candidate.rect.cgRect, fontSize: candidate.fontSize
                   ) {
                    overlay = candidate
                    masked = maskedPNG
                }
                guard !Task.isCancelled, hosts.contains(source.host),
                      UIApplication.shared.applicationState == .active else { return }
                store.save(
                    png: png, key: source.key, family: family, version: source.version, revision: source.revision,
                    overlay: overlay, maskedPNG: masked
                )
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

    /// One capture's result: the full snapshot, plus the lifted timer (if any) with its hidden-digits capture.
    struct Capture {
        let image: UIImage
        let overlay: WidgetTimerOverlay?
        let maskedImage: UIImage?
    }

    private let address: URL
    private let size: CGSize
    private let source: WidgetSource
    private let client: PiClient
    private let webView: WKWebView
    private var widgetFrame: WKFrameInfo?
    private var jsContinuation: CheckedContinuation<String, Error>?
    private var snapshotContinuation: CheckedContinuation<UIImage, Error>?

    private var readyWaiter: CheckedContinuation<Void, Error>?
    private var failure: Error?
    private var started = false
    private var ready = false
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
        self.size = size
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

    /// Waits for the page, its widget frame's paint and its state, sleeps `settle`, probes the widget frame's DOM
    /// for a countdown, takes the full snapshot, and — when a timer is found and hiding its ink keeps the layout —
    /// takes the hidden-digits snapshot too. The deadline covers the whole run: if any WebKit wait (load, probe,
    /// hide, snapshot) stops answering, `fail(Failure.timeout)` resumes it and the capture task is cancelled. On any
    /// failure the web view is torn down and nothing is returned (the Genui fallback stays).
    func capture(settle: Duration, timeout: Duration) async throws -> Capture {
        if let failure { throw failure }
        if Task.isCancelled { throw CancellationError() }
        let work = Task<Capture, Error> { @MainActor [weak self] in
            guard let self else { throw CancellationError() }
            return try await self.performCapture(settle: settle)
        }
        let deadline = Task<Void, Never> { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.fail(Failure.timeout)
            work.cancel()
        }
        defer { deadline.cancel() }
        do {
            let result = try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
                Task { @MainActor in self.fail(CancellationError()) }
            }
            cleanup()
            return result
        } catch {
            work.cancel()
            cleanup()
            if let failure { throw failure }
            throw error
        }
    }

    private func performCapture(settle: Duration) async throws -> Capture {
        try checkAborted()
        try await waitReady()
        try checkAborted()
        try await Task.sleep(for: settle)
        try checkAborted()
        let probe = await probeTimer()
        try checkAborted()
        let image = try await takeSnapshot()
        try checkAborted()
        var overlay: WidgetTimerOverlay?
        var maskedImage: UIImage?
        if let candidate = probe?.overlay, let viewport = probe?.viewport, let frame = widgetFrame {
            do {
                let hide = try await hideTimer(in: frame)
                try checkAborted()
                if WidgetTimerProbeRules.geometryUnchanged(
                    hide, expected: candidate.rect.cgRect, canvas: size, viewport: viewport
                ) {
                    try? await Task.sleep(for: .milliseconds(40))
                    try checkAborted()
                    maskedImage = try await takeSnapshot()
                    try checkAborted()
                    overlay = candidate
                }
            } catch {
                if let failure { throw failure }
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                overlay = nil
                maskedImage = nil
            }
            await restoreTimer(in: frame)
            try checkAborted()
        }
        return Capture(image: image, overlay: overlay, maskedImage: maskedImage)
    }

    /// Throws the first failure (a deadline or a page error) or a cancellation; checked between every async step so
    /// a captured page never goes on to the next step after its deadline passed.
    private func checkAborted() throws {
        if let failure { throw failure }
        if Task.isCancelled { throw CancellationError() }
    }

    private func waitReady() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if let failure {
                    continuation.resume(throwing: failure)
                    return
                }
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if ready {
                    continuation.resume()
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
    }

    private func takeSnapshot() async throws -> UIImage {
        try checkAborted()
        let configuration = WKSnapshotConfiguration()
        configuration.rect = webView.bounds
        configuration.snapshotWidth = NSNumber(value: Double(webView.bounds.width))
        configuration.afterScreenUpdates = true
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let failure {
                    continuation.resume(throwing: failure)
                    return
                }
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                guard snapshotContinuation == nil else {
                    continuation.resume(throwing: Failure.notReady)
                    return
                }
                snapshotContinuation = continuation
                webView.takeSnapshot(with: configuration) { [weak self] image, error in
                    self?.finishSnapshot(image: image, error: error)
                }
            }
        } onCancel: {
            Task { @MainActor in self.fail(CancellationError()) }
        }
    }

    private func finishSnapshot(image: UIImage?, error: Error?) {
        guard let continuation = snapshotContinuation else { return }
        snapshotContinuation = nil
        if let image {
            continuation.resume(returning: image)
        } else {
            continuation.resume(throwing: error ?? Failure.snapshotFailed)
        }
    }

    private func cleanup() {
        guard !cleanedUp else { return }
        cleanedUp = true
        cancelJavaScript()
        webView.navigationDelegate = nil
        webView.stopLoading()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "piWidget")
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "piSnapshot")
        webView.removeFromSuperview()
    }

    // MARK: the timer probe

    /// Probes the widget frame's DOM for a visible countdown; nil when there is none, more than one, the viewport
    /// is not a simple 1:1 frame, or the samples do not support a lift. Runs in an isolated content world so page
    /// globals stay untouched (the DOM is shared, as it must be to measure it).
    private func probeTimer() async -> (overlay: WidgetTimerOverlay, viewport: WidgetTimerProbe.Viewport)? {
        guard let frame = widgetFrame,
              let json = try? await callJavaScript(Self.timerProbe, in: frame),
              let data = json.data(using: .utf8),
              let probe = try? JSONDecoder().decode(WidgetTimerProbe.self, from: data),
              let viewport = probe.viewport,
              let overlay = WidgetTimerProbeRules.overlay(probe: probe, canvas: size) else { return nil }
        return (overlay, viewport)
    }

    private func hideTimer(in frame: WKFrameInfo) async throws -> WidgetTimerHide {
        let json = try await callJavaScript(Self.timerHide, in: frame)
        guard let data = json.data(using: .utf8),
              let hide = try? JSONDecoder().decode(WidgetTimerHide.self, from: data),
              hide.ok else { throw Failure.notReady }
        return hide
    }

    private func restoreTimer(in frame: WKFrameInfo) async {
        _ = try? await callJavaScript(Self.timerRestore, in: frame)
    }

    /// Runs one script in the widget frame's isolated world and returns its string result. A cancelled task resumes
    /// the waiter at once (the page may never answer a script while the web view is being torn down).
    private func callJavaScript(_ body: String, in frame: WKFrameInfo) async throws -> String {
        try checkAborted()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                if let failure {
                    continuation.resume(throwing: failure)
                    return
                }
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                guard jsContinuation == nil else {
                    continuation.resume(throwing: Failure.notReady)
                    return
                }
                jsContinuation = continuation
                webView.callAsyncJavaScript(
                    body, arguments: [:], in: frame, in: .defaultClient,
                    completionHandler: { [weak self] result in self?.finishJavaScript(result) }
                )
            }
        } onCancel: {
            Task { @MainActor in self.fail(CancellationError()) }
        }
    }

    private func finishJavaScript(_ result: Result<Any, any Error>) {
        guard let continuation = jsContinuation else { return }
        jsContinuation = nil
        switch result {
        case .success(let value):
            if let text = value as? String {
                continuation.resume(returning: text)
            } else {
                continuation.resume(throwing: Failure.notReady)
            }
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    private func cancelJavaScript() {
        guard let continuation = jsContinuation else { return }
        jsContinuation = nil
        continuation.resume(throwing: CancellationError())
    }

    private func checkReady() {
        guard failure == nil, !ready, mainLoaded, painted, stateDone, statePending == 0 else { return }
        ready = true
        readyWaiter?.resume()
        readyWaiter = nil
    }

    /// The first failure wins and resumes every wait in flight — the load wait, a JS probe/hide/restore call and a
    /// snapshot — so a deadline can interrupt any step of the capture, not only loading.
    private func fail(_ error: Error) {
        guard failure == nil else { return }
        failure = error
        if let waiter = readyWaiter {
            readyWaiter = nil
            waiter.resume(throwing: error)
        }
        if let continuation = jsContinuation {
            jsContinuation = nil
            continuation.resume(throwing: error)
        }
        if let continuation = snapshotContinuation {
            snapshotContinuation = nil
            continuation.resume(throwing: error)
        }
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
            widgetFrame = message.frameInfo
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

    // MARK: the timer probe scripts (run in the widget frame's default client world)

    /// Finds one visible, unobscured, single-line leaf whose trimmed text is a `mm:ss` / `hh:mm:ss` countdown, then
    /// samples it three times about a second apart (wall and monotonic times, element/text rects, computed style).
    /// Returns a bounded JSON string; nothing but numbers/flags and the short candidate text leaves the page. The
    /// element is remembered in this world's `globalThis` for the hide/restore calls; a page script never sees it.
    private static let timerProbe = #"""
        const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
        const countdown = /^\d{1,2}:\d{2}(?::\d{2})?$/;
        const number = (value) => {
          const n = parseFloat(String(value));
          return Number.isFinite(n) ? n : NaN;
        };
        const parseColor = (value) => {
          const text = String(value || "").trim().toLowerCase();
          const alphaOf = (raw) => {
            const part = String(raw).trim();
            if (part.endsWith("%")) {
              const percent = parseFloat(part);
              return Number.isFinite(percent) ? percent / 100 : NaN;
            }
            const n = Number(part);
            return Number.isFinite(n) ? n : NaN;
          };
          const channelsOf = (tokens) => tokens.map((token) => {
            const part = String(token).trim();
            if (part.endsWith("%")) return NaN;
            const n = Number(part);
            return Number.isFinite(n) ? n : NaN;
          });
          let match = text.match(/^rgba?\(([^)]+)\)$/);
          if (match) {
            const tokens = match[1].split(/[\s,\/]+/).filter(Boolean);
            if (tokens.length === 3 || tokens.length === 4) {
              const channels = channelsOf(tokens.slice(0, 3));
              const alpha = tokens.length === 4 ? alphaOf(tokens[3]) : 1;
              if (channels.every(Number.isFinite) && Number.isFinite(alpha)) {
                return [channels[0] / 255, channels[1] / 255, channels[2] / 255, alpha];
              }
            }
            return null;
          }
          match = text.match(/^color\(srgb\s+([^)]+)\)$/);
          if (match) {
            const tokens = match[1].split(/[\s\/]+/).filter(Boolean);
            if (tokens.length === 3 || tokens.length === 4) {
              const channels = tokens.slice(0, 3).map((token) => {
                const n = Number(token);
                return Number.isFinite(n) ? n : NaN;
              });
              const alpha = tokens.length === 4 ? alphaOf(tokens[3]) : 1;
              if (channels.every(Number.isFinite) && Number.isFinite(alpha)) {
                return [channels[0], channels[1], channels[2], alpha];
              }
            }
          }
          return null;
        };
        const rectOf = (r) => ({ x: r.x, y: r.y, w: r.width, h: r.height });
        const styleOf = (el) => {
          const cs = getComputedStyle(el);
          const color = parseColor(cs.color);
          const weight = Number(cs.fontWeight);
          const fontSize = number(cs.fontSize);
          const letterSpacing = cs.letterSpacing === "normal" ? 0 : number(cs.letterSpacing);
          const opacity = number(cs.opacity);
          const numeric = String(cs.fontVariantNumeric || "").toLowerCase();
          const family = String(cs.fontFamily || "");
          return {
            fontSize,
            fontWeight: Number.isFinite(weight) ? weight : 400,
            letterSpacing,
            opacity: Number.isFinite(opacity) ? opacity : 1,
            color: color || [],
            textAlign: String(cs.textAlign || "start").toLowerCase(),
            direction: String(cs.direction || "ltr").toLowerCase(),
            writingMode: String(cs.writingMode || "horizontal-tb").toLowerCase(),
            whiteSpace: String(cs.whiteSpace || "").toLowerCase(),
            tabular: numeric.includes("tabular-nums") || /mono/i.test(family),
          };
        };
        const textRange = (el) => {
          const range = document.createRange();
          range.selectNodeContents(el);
          const rects = Array.from(range.getClientRects());
          const rect = rectOf(range.getBoundingClientRect());
          if (range.detach) range.detach();
          return { rect, lines: rects.length };
        };
        const hidden = (el) => {
          if (el.closest("[hidden]")) return true;
          const cs = getComputedStyle(el);
          if (cs.display === "none" || cs.visibility !== "visible") return true;
          if (number(cs.opacity) <= 0.05) return true;
          for (let parent = el.parentElement; parent; parent = parent.parentElement) {
            const pcs = getComputedStyle(parent);
            if (pcs.display === "none" || pcs.visibility === "hidden" || pcs.visibility === "collapse") return true;
            // An ancestor's opacity or filter changes the painted colour; the overlay samples only the leaf's own
            // colour and opacity, so such a timer keeps the full snapshot instead.
            if (number(pcs.opacity) < 0.999) return true;
            if (pcs.filter && pcs.filter !== "none") return true;
          }
          for (let node = el; node && node !== document.documentElement; node = node.parentElement) {
            const ncs = getComputedStyle(node);
            if (ncs.transform && ncs.transform !== "none") return true;
          }
          return false;
        };
        const inspect = (el) => {
          if (!el || !(el instanceof HTMLElement) || !el.isConnected) return null;
          if (el.children.length !== 0) return null;
          const tag = el.tagName;
          if (tag === "SCRIPT" || tag === "STYLE" || tag === "TEMPLATE" || tag === "NOSCRIPT") return null;
          const text = String(el.textContent || "").trim();
          if (!text || text.length > 12 || !countdown.test(text)) return null;
          const pseudo = (value) => value && value !== "none" && value !== "normal" && value !== '\"\"' && value !== "''";
          if (pseudo(getComputedStyle(el, "::before").content) || pseudo(getComputedStyle(el, "::after").content)) return null;
          if (hidden(el)) return null;
          const computed = getComputedStyle(el);
          // Painted marks the hide call does not suppress (glyph stroke, underline/line-through, gradient clipped to
          // the text, or a filter that recolours it) would stay in the masked capture; keep the full snapshot then.
          const strokeWidth = number(computed.getPropertyValue("-webkit-text-stroke-width"));
          if (Number.isFinite(strokeWidth) && strokeWidth > 0.01) return null;
          const decoration = String(computed.textDecorationLine || computed.getPropertyValue("text-decoration-line") || "none").trim().toLowerCase();
          if (decoration !== "none") return null;
          const clip = String(computed.webkitBackgroundClip || computed.backgroundClip || computed.getPropertyValue("background-clip") || "").toLowerCase();
          if (clip.split(",").some((part) => part.trim() === "text")) return null;
          if (computed.filter && computed.filter !== "none") return null;
          const range = textRange(el);
          if (range.lines !== 1) return null;
          const element = rectOf(el.getBoundingClientRect());
          if (!(element.w > 0 && element.h > 0 && range.rect.w > 0 && range.rect.h > 0)) return null;
          if (element.x < -0.5 || element.y < -0.5 || element.x + element.w > window.innerWidth + 0.5 || element.y + element.h > window.innerHeight + 0.5) return null;
          const cx = Math.min(window.innerWidth - 0.5, Math.max(0.5, range.rect.x + range.rect.w / 2));
          const cy = Math.min(window.innerHeight - 0.5, Math.max(0.5, range.rect.y + range.rect.h / 2));
          const top = document.elementFromPoint(cx, cy);
          const unobscured = !!top && (top === el || el.contains(top));
          return {
            el, text, element, textRect: range.rect,
            sample: {
              text, t: Date.now(), mono: performance.now(),
              rect: element, textRect: range.rect, style: styleOf(el),
              visible: true, leaf: el.children.length === 0, singleLine: true, unobscured,
            },
          };
        };
        const found = [];
        for (const el of Array.from(document.querySelectorAll("*"))) {
          const candidate = inspect(el);
          if (candidate) found.push(candidate);
        }
        if (found.length !== 1) {
          return JSON.stringify({ status: found.length === 0 ? "none" : "ambiguous", candidates: found.length });
        }
        const el = found[0].el;
        const samples = [];
        for (let index = 0; index < 3; index += 1) {
          if (index > 0) await sleep(1050);
          const current = inspect(el);
          if (!current || current.el !== el || !current.sample.unobscured) {
            return JSON.stringify({ status: "unstable", candidates: 1 });
          }
          samples.push(current.sample);
        }
        globalThis.__pimTimer = el;
        const vv = window.visualViewport;
        return JSON.stringify({
          status: "candidate",
          candidates: 1,
          viewport: {
            width: window.innerWidth, height: window.innerHeight,
            scale: vv ? vv.scale : 1,
            offsetLeft: vv ? vv.offsetLeft : 0,
            offsetTop: vv ? vv.offsetTop : 0,
            scrollX: window.scrollX, scrollY: window.scrollY,
            dpr: window.devicePixelRatio || 1,
          },
          samples,
        });
        """#

    /// Suppresses only the remembered leaf's text paint (transparent glyphs, no text shadow, caret off) and returns
    /// the element's rect before and after the change, after two animation frames (or 150 ms). Layout, background
    /// and the card stay untouched; the swift side restores the inline styles and audits the capture.
    private static let timerHide = #"""
        const el = globalThis.__pimTimer;
        if (!el || !el.isConnected) return JSON.stringify({ ok: false });
        const rect = (r) => ({ x: r.x, y: r.y, w: r.width, h: r.height });
        const before = rect(el.getBoundingClientRect());
        const props = ["color", "-webkit-text-fill-color", "text-shadow", "caret-color"];
        globalThis.__pimTimerSaved = props.map((name) => ({
          name,
          value: el.style.getPropertyValue(name),
          priority: el.style.getPropertyPriority(name),
        }));
        el.style.setProperty("color", "transparent", "important");
        el.style.setProperty("-webkit-text-fill-color", "transparent", "important");
        el.style.setProperty("text-shadow", "none", "important");
        el.style.setProperty("caret-color", "transparent", "important");
        await new Promise((resolve) => {
          let done = false;
          const finish = () => { if (!done) { done = true; resolve(); } };
          requestAnimationFrame(() => requestAnimationFrame(finish));
          setTimeout(finish, 150);
        });
        return JSON.stringify({ ok: true, before, after: rect(el.getBoundingClientRect()) });
        """#

    /// Restores the inline styles `timerHide` saved, so the page's own DOM is left as it was before the capture.
    private static let timerRestore = #"""
        const el = globalThis.__pimTimer;
        const saved = globalThis.__pimTimerSaved;
        if (el && saved) {
          for (const item of saved) {
            if (item.value) el.style.setProperty(item.name, item.value, item.priority);
            else el.style.removeProperty(item.name);
          }
        }
        globalThis.__pimTimerSaved = null;
        return JSON.stringify({ ok: true });
        """#
}
