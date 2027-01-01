import SwiftUI
import WebKit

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

    private var widget: String { item.widget ?? "" }
    private var shown: Int { version ?? item.version ?? 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            strip
            Divider()
            if let address {
                WidgetWebView(address: address, height: $height, failure: $failure)
                    .frame(height: height)
            } else if let failure {
                Notice(text: failure).padding(14)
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
        do {
            let frame = try await model.client.widgetFrame(widget, in: session, version: item.version)
            guard let url = URL(string: frame.url, relativeTo: model.client.account.origin),
                  Self.onSamePi(url, model.client.account.origin) else {
                throw PiError.refused("The widget’s address isn’t this Pi.")
            }
            version = frame.version
            address = url
        } catch {
            failure = error.localizedDescription
        }
        // The widget's errors are the newest version's: another version's errors are none the card can show.
        if let list = try? await model.client.widgets(in: session), let row = list.first(where: { $0.id == widget }) {
            newest = row.version
            errors = row.errors
        }
    }

    /// Whether `url` is on `origin` (the same scheme, host and port): the sign-in token in its query goes nowhere else.
    private static func onSamePi(_ url: URL, _ origin: URL) -> Bool {
        url.scheme == origin.scheme && url.host() == origin.host() && url.port == origin.port
    }
}

/// The widget's frame in a web view of its own: it keeps nothing between loads, has none of Pi's page, and takes the
/// height its page lays out at, so the transcript scrolls and not the frame.
private struct WidgetWebView: UIViewRepresentable {
    let address: URL
    @Binding var height: CGFloat
    @Binding var failure: String?

    func makeCoordinator() -> Coordinator { Coordinator(height: $height, failure: $failure) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // In memory alone and empty: the frame keeps nothing, and nothing of Pi's page is here for it to see.
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.watch(view)
        context.coordinator.load(address, in: view)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.load(address, in: view)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let height: Binding<CGFloat>
        private let failure: Binding<String?>
        /// The address the view holds now: a new one (a reload's fresh token) loads, the same one is left alone.
        private var loaded: URL?
        private var seen: NSKeyValueObservation?

        init(height: Binding<CGFloat>, failure: Binding<String?>) {
            self.height = height
            self.failure = failure
        }

        /// The page's height as it lays out.
        func watch(_ view: WKWebView) {
            seen = view.scrollView.observe(\.contentSize, options: [.new]) { [weak self] _, change in
                let content = change.newValue?.height ?? 0
                Task { @MainActor in self?.resized(content) }
            }
        }

        func load(_ address: URL, in view: WKWebView) {
            guard loaded != address else { return }
            loaded = address
            view.load(URLRequest(url: address))
        }

        @MainActor private func resized(_ content: CGFloat) {
            guard content > 0 else { return }
            let next = min(max(content, 80), 2400)
            if abs(next - height.wrappedValue) > 0.5 { height.wrappedValue = next }
        }

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            // The frame stays on the one address its token was signed for: nothing it points at is followed here.
            guard let url = action.request.url, url == loaded else { return .cancel }
            return .allow
        }

        func webView(_ view: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            failed(error)
        }

        func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            failed(error)
        }

        @MainActor private func failed(_ error: any Error) {
            failure.wrappedValue = error.localizedDescription
        }
    }
}
