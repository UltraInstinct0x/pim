import SwiftUI
import WebKit

/// Pi Roam's own page inside the app, signed in as the person: for what the app has no screen for (a remote desktop, a
/// board, a widget, a terminal, a whole app). It is pushed like any other screen of Pim, so it has the same back button
/// and no chrome of its own.
struct PiPage: View {
    /// Where on the page, as Pi's links write it.
    let path: String
    @Environment(SessionsModel.self) private var model

    /// Pi Roam's page needs the Navigation API, which iOS has since 26.2.
    static var works: Bool { if #available(iOS 26.2, *) { true } else { false } }

    /// A session's own page: the arrival address Pi resolves.
    static func sessionPath(_ id: String) -> String { "/at/w/\(id)" }

    var body: some View {
        Page(account: model.client.account, path: path)
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("Pi Roam")
            .navigationSubtitle(model.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(.hidden, for: .tabBar)
    }

    struct Page: UIViewRepresentable {
        let account: Account
        let path: String

        var catalog: (([RoamAppEntry]) -> Void)? = nil

        func makeCoordinator() -> Coordinator { Coordinator(origin: account.origin, catalog: catalog) }

        func makeUIView(context: Context) -> WKWebView {
            let configuration = WKWebViewConfiguration()
            // Kept in memory alone: the sign-in stays in the keychain.
            configuration.websiteDataStore = .nonPersistent()
            configuration.allowsInlineMediaPlayback = true
            if catalog != nil {
                configuration.userContentController.add(context.coordinator, name: "pimCatalog")
            }
            if let values = try? JSONEncoder().encode([account.origin.absoluteString, account.token]), let given = String(data: values, encoding: .utf8) {
                let source = "(([origin, token]) => { if (location.origin === origin) localStorage.setItem('pi.sign-in', token) })(\(given))"
                configuration.userContentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            let view = WKWebView(frame: .zero, configuration: configuration)
            view.navigationDelegate = context.coordinator
            view.isOpaque = false
            view.backgroundColor = UIColor(Look.canvas)
            if let url = URL(string: path, relativeTo: account.origin), context.coordinator.owns(url) {
                view.load(URLRequest(url: url))
            }
            return view
        }

        func updateUIView(_ view: WKWebView, context: Context) {}
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let origin: URL
        let catalog: (([RoamAppEntry]) -> Void)?

        init(origin: URL, catalog: (([RoamAppEntry]) -> Void)?) {
            self.origin = origin
            self.catalog = catalog
        }

        func owns(_ url: URL) -> Bool {
            url.scheme == origin.scheme && url.host() == origin.host() && url.port == origin.port
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let catalog, message.name == "pimCatalog", message.frameInfo.isMainFrame,
                  let url = message.frameInfo.request.url, owns(url),
                  let rows = message.body as? [[String: String]], rows.count <= 1000 else { return }
            var seen = Set<String>()
            catalog(rows.compactMap(RoamAppEntry.init).filter { seen.insert($0.id).inserted })
        }

        /// Pi's page stays here; any other opens in the browser.
        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, action.targetFrame?.isMainFrame != false else { return .allow }
            if owns(url) { return .allow }
            if catalog != nil { return .cancel }
            if url.scheme == "https" || url.scheme == "http" { await UIApplication.shared.open(url) }
            return .cancel
        }
    }
}
