import SwiftUI
import WebKit

/// Pi Roam's own page inside the app, signed in as the person: for what the app has no screen for (a remote desktop, a
/// board, a widget, a terminal).
struct PiPage: View {
    /// Where on the page, as Pi's links write it.
    let path: String
    @Environment(SessionsModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// Pi Roam's page needs the Navigation API, which iOS has since 26.2.
    static var works: Bool { if #available(iOS 26.2, *) { true } else { false } }

    static func session(_ id: String) -> PiPage { PiPage(path: "/at/w/\(id)") }

    var body: some View {
        NavigationStack {
            Page(account: model.client.account, path: path)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Pi Roam")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { dismiss() } }
        }
        .interactiveDismissDisabled()
    }

    private struct Page: UIViewRepresentable {
        let account: Account
        let path: String

        func makeCoordinator() -> Coordinator { Coordinator(origin: account.origin) }

        func makeUIView(context: Context) -> WKWebView {
            let configuration = WKWebViewConfiguration()
            // Kept in memory alone: the sign-in stays in the keychain.
            configuration.websiteDataStore = .nonPersistent()
            configuration.allowsInlineMediaPlayback = true
            if let values = try? JSONEncoder().encode([account.origin.absoluteString, account.token]), let given = String(data: values, encoding: .utf8) {
                let source = "(([origin, token]) => { if (location.origin === origin) localStorage.setItem('pi.sign-in', token) })(\(given))"
                configuration.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            let view = WKWebView(frame: .zero, configuration: configuration)
            view.navigationDelegate = context.coordinator
            view.isOpaque = false
            view.backgroundColor = UIColor(Theme.canvas)
            if let url = URL(string: path, relativeTo: account.origin) { view.load(URLRequest(url: url)) }
            return view
        }

        func updateUIView(_ view: WKWebView, context: Context) {}
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let origin: URL
        init(origin: URL) { self.origin = origin }

        /// Pi's page stays here; any other opens in the browser.
        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, action.targetFrame?.isMainFrame != false else { return .allow }
            if url.host() == origin.host(), url.port == origin.port { return .allow }
            if url.scheme == "https" || url.scheme == "http" { await UIApplication.shared.open(url) }
            return .cancel
        }
    }
}
