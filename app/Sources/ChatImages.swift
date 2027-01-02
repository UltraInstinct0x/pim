import ImageIO
import SwiftUI
import UIKit

/// A picture decoded off the main thread: its image plus the source's pixel size (for the viewer's hit testing).
nonisolated struct DecodedPicture: @unchecked Sendable {
    let image: UIImage
    let pixelWidth: Int
    let pixelHeight: Int
}

/// Checking and decoding transcript pictures: only an allowlisted raster type whose bytes carry that type's magic
/// signature, within the pixel cap, decoded and downsampled with ImageIO off the main thread.
nonisolated enum ChatImageDecoder {
    @concurrent
    static func decode(_ data: Data, mime: String) async throws -> DecodedPicture {
        let expected = mime.lowercased()
        guard ImageRules.allowedMime(expected), ImageRules.matchesSignature(data, mime: expected) else {
            throw ImageLoadError.unsupported("This picture’s type can’t be shown.")
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw ImageLoadError.unsupported("This picture can’t be read.")
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as NSDictionary?,
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              ImageRules.dimensionsAllowed(width: width, height: height) else {
            throw ImageLoadError.unsupported("This picture is too large to show.")
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: ImageRules.maxDecodeEdge,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ImageLoadError.unsupported("This picture can’t be read.")
        }
        return DecodedPicture(image: UIImage(cgImage: cgImage), pixelWidth: width, pixelHeight: height)
    }
}

/// The in-memory picture cache: coalesced per picture, cancellable when its views scroll away, scoped to the sign-in
/// and session in its keys, and cleared on sign-out or an access denial. No disk cache in v1.
actor ChatImageStore {
    static let shared = ChatImageStore()

    private final class Flight: @unchecked Sendable {
        let task: Task<UIImage, Error>
        var waiters = 0
        init(task: Task<UIImage, Error>) { self.task = task }
    }

    private final class Waiter: @unchecked Sendable {
        let flight: Flight
        var done = false
        init(flight: Flight) { self.flight = flight }
    }

    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 80 * 1024 * 1024
        return cache
    }()
    private var flights: [String: Flight] = [:]

    /// `image`'s decoded picture, from memory or one coalesced fetch. A cancelled caller is dropped (the fetch is
    /// cancelled when its last waiter leaves); an access denial clears the whole memory cache.
    func load(_ image: TranscriptImage, session: String, agent: String?, client: PiClient) async throws -> UIImage {
        guard ImageRules.allowedMime(image.mime) else {
            throw ImageLoadError.unsupported("This picture’s type can’t be shown.")
        }
        let key = ImageRules.cacheKey(account: client.account.id, session: session, agent: agent, image: image)
        if let cached = cache.object(forKey: key as NSString) { return cached }
        let flight: Flight
        if let existing = flights[key] {
            flight = existing
        } else {
            let made = Flight(task: Task<UIImage, Error> {
                let data = try await client.image(image, in: session, agent: agent)
                let decoded = try await ChatImageDecoder.decode(data, mime: image.mime)
                return decoded.image
            })
            flights[key] = made
            flight = made
        }
        flight.waiters += 1
        let token = Waiter(flight: flight)
        let loaded: UIImage
        do {
            loaded = try await withTaskCancellationHandler {
                try await flight.task.value
            } onCancel: {
                Task { await self.cancel(token, key: key) }
            }
        } catch {
            release(token, key: key)
            if Self.isAccessDenial(error) { clearLocked() }
            throw error
        }
        release(token, key: key)
        if Task.isCancelled { throw CancellationError() }
        let cost = Int(max(loaded.size.width, 1) * max(loaded.size.height, 1) * loaded.scale * loaded.scale * 4)
        cache.setObject(loaded, forKey: key as NSString, cost: cost)
        return loaded
    }

    /// Lets every picture go and cancels what is loading (sign-out, access denial).
    func clear() {
        clearLocked()
    }

    private func release(_ token: Waiter, key: String) {
        guard !token.done else { return }
        token.done = true
        token.flight.waiters -= 1
        guard token.flight.waiters <= 0 else { return }
        if flights[key] === token.flight { flights[key] = nil }
        token.flight.task.cancel()
    }

    private func cancel(_ token: Waiter, key: String) {
        guard !token.done else { return }
        token.done = true
        token.flight.waiters -= 1
        guard token.flight.waiters <= 0 else { return }
        if flights[key] === token.flight { flights[key] = nil }
        token.flight.task.cancel()
    }

    private func clearLocked() {
        cache.removeAllObjects()
        for flight in flights.values { flight.task.cancel() }
        flights.removeAll()
    }

    private nonisolated static func isAccessDenial(_ error: Error) -> Bool {
        if let error = error as? ImageLoadError, case .denied = error { return true }
        if let error = error as? PiError, case .signedOut = error { return true }
        return false
    }
}

/// One picture's view state: loading, loaded, or failed with what kind of failure.
enum ChatImagePhase {
    case loading
    case loaded(UIImage)
    case failed(ImageLoadError)
}

/// What a view shows when its picture load threw: `nil` when the view's own task was cancelled (it scrolled away
/// or went off screen, so there is nothing to show); otherwise the failure its fallback draws. A shared flight that
/// another picture's access denial (or a sign-out) cleared throws `CancellationError` while the view itself still
/// stands: that is a retryable failure, never a silent spinner waiting on an id that never reloads.
nonisolated func chatImageFailure(of error: Error, taskCancelled: Bool) -> ImageLoadError? {
    if taskCancelled { return nil }
    if error is CancellationError { return .retryable("Couldn’t load this picture.") }
    if let error = error as? ImageLoadError { return error }
    if let error = error as? PiError, case .signedOut = error { return .denied }
    return .retryable(error.localizedDescription)
}

/// Loads one picture for a view, returning `nil` when its task was cancelled (the view scrolled away).
@MainActor
func loadedChatImage(
    image: TranscriptImage, session: String, agent: String?, client: PiClient
) async -> ChatImagePhase? {
    do {
        let picture = try await ChatImageStore.shared.load(image, session: session, agent: agent, client: client)
        return Task.isCancelled ? nil : .loaded(picture)
    } catch {
        guard let failure = chatImageFailure(of: error, taskCancelled: Task.isCancelled) else { return nil }
        return .failed(failure)
    }
}

/// A failed picture's fallback: a distinct mark and line for a gone, denied, unsupported or retryable one; Retry only
/// where trying again can help.
struct ChatImageFallback: View {
    let error: ImageLoadError
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.pi(.footnote))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if case .retryable = error {
                Button("Retry", systemImage: "arrow.clockwise", action: retry)
                    .font(.pi(.footnote))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(12)
        .background(.fill.quaternary, in: .rect(cornerRadius: 14))
    }

    private var symbol: String {
        switch error {
        case .missing: "photo"
        case .denied: "lock"
        case .unsupported: "exclamationmark.triangle"
        case .retryable: "wifi.exclamationmark"
        }
    }

    private var message: String {
        switch error {
        case .missing: "Picture isn’t available."
        case .denied: "You don’t have access to this picture."
        case .unsupported: "This picture can’t be shown."
        case .retryable: "Couldn’t load this picture."
        }
    }
}

/// One picture's thumbnail (or square grid cell), loading through the shared store with scroll cancellation.
struct ChatImageTile: View {
    let image: TranscriptImage
    let session: String
    var agent: String?
    var square = false
    /// Opens the viewer. Only a loaded picture takes the tap: a failed picture's Retry stays its own button.
    var onTap: (() -> Void)? = nil
    @Environment(SessionsModel.self) private var model
    @State private var phase: ChatImagePhase = .loading
    @State private var attempt = 0

    private var loaded: Bool {
        if case .loaded = phase { return true }
        return false
    }

    var body: some View {
        Group {
            if square {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { content }
            } else {
                content.frame(maxWidth: .infinity, maxHeight: 280, alignment: .leading)
            }
        }
        .clipShape(.rect(cornerRadius: 14))
        .contentShape(.rect)
        .onTapGesture { if loaded { onTap?() } }
        .accessibilityAddTraits(loaded && onTap != nil ? .isButton : [])
        .accessibilityAction { if loaded { onTap?() } }
        .task(id: "\(image.id):\(attempt)") { await load() }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            if square {
                ZStack {
                    Rectangle().fill(.fill.tertiary)
                    ProgressView().controlSize(.small)
                }
            } else {
                RoundedRectangle(cornerRadius: 14).fill(.fill.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 150, maxHeight: 200)
                    .overlay { ProgressView().controlSize(.small) }
            }
        case .loaded(let picture):
            if square {
                GeometryReader { cell in
                    Image(uiImage: picture).resizable().scaledToFill()
                        .frame(width: cell.size.width, height: cell.size.height)
                        .clipped()
                }
            } else {
                Image(uiImage: picture).resizable().scaledToFit()
            }
        case .failed(let error):
            ChatImageFallback(error: error) { attempt += 1 }
        }
    }

    private func load() async {
        if case .loaded = phase { return }
        phase = .loading
        guard let next = await loadedChatImage(image: image, session: session, agent: agent, client: model.client) else { return }
        phase = next
    }
}

private struct ChatViewerSelection: Identifiable {
    let index: Int
    var id: Int { index }
}

/// A picture or a grid of them: one fits the chat width (capped at 280pt high); several are a four-cell grid whose last
/// cell counts the rest ("+N"). A tap opens the zoomable viewer.
struct ChatImageGrid: View {
    let images: [TranscriptImage]
    var session = ""
    var agent: String?
    @State private var viewer: ChatViewerSelection?

    var body: some View {
        Group {
            if !images.isEmpty {
                if images.count == 1 {
                    ChatImageTile(image: images[0], session: session, agent: agent) {
                        viewer = ChatViewerSelection(index: 0)
                    }
                    .accessibilityLabel(label(images[0]))
                } else {
                    let shown = Array(images.prefix(4))
                    let extra = images.count - shown.count
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, image in
                            ChatImageTile(image: image, session: session, agent: agent, square: true) {
                                viewer = ChatViewerSelection(index: index)
                            }
                            .overlay {
                                if index == shown.count - 1, extra > 0 {
                                    ZStack {
                                        Color.black.opacity(0.45)
                                        Text("+\(extra)").font(.title2.weight(.semibold)).foregroundStyle(.white)
                                    }
                                    .clipShape(.rect(cornerRadius: 14))
                                    .allowsHitTesting(false)
                                }
                            }
                            .accessibilityLabel(label(image) + (index == shown.count - 1 && extra > 0 ? ", and \(extra) more" : ""))
                        }
                    }
                }
            }
        }
        .fullScreenCover(item: $viewer) { selection in
            ChatImageViewer(images: images, start: selection.index, session: session, agent: agent)
        }
    }

    private func label(_ image: TranscriptImage) -> String {
        if let alt = image.alt, !alt.isEmpty { return alt }
        if let name = image.name, !name.isEmpty { return "Picture \(name)" }
        return "Picture"
    }
}

/// The zoomable viewer: pages through the gallery with a pinch or double-tap zoom on each picture.
struct ChatImageViewer: View {
    let images: [TranscriptImage]
    let session: String
    var agent: String?
    @State private var index: Int
    @Environment(\.dismiss) private var dismiss

    init(images: [TranscriptImage], start: Int, session: String, agent: String?) {
        self.images = images
        self.session = session
        self.agent = agent
        _index = State(initialValue: max(0, min(start, max(images.count - 1, 0))))
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $index) {
                ForEach(Array(images.enumerated()), id: \.element.id) { offset, image in
                    ChatZoomablePage(image: image, session: session, agent: agent)
                        .tag(offset)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: images.count > 1 ? .automatic : .never))
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var title: String {
        if images.indices.contains(index), let name = images[index].name, !name.isEmpty { return name }
        return images.count > 1 ? "Picture \(index + 1) of \(images.count)" : "Picture"
    }
}

private struct ChatZoomablePage: View {
    let image: TranscriptImage
    let session: String
    var agent: String?
    @Environment(SessionsModel.self) private var model
    @State private var phase: ChatImagePhase = .loading
    @State private var attempt = 0
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        GeometryReader { screen in
            Group {
                switch phase {
                case .loading:
                    ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                case .loaded(let picture):
                    ScrollView(zoom > 1 ? [.horizontal, .vertical] : []) {
                        Image(uiImage: picture).resizable().scaledToFit()
                            .frame(width: screen.size.width * zoom * pinch, height: screen.size.height * zoom * pinch)
                    }
                    .gesture(MagnifyGesture()
                        .updating($pinch) { value, pinch, _ in pinch = value.magnification }
                        .onEnded { zoom = min(max(zoom * $0.magnification, 1), 5) })
                    .onTapGesture(count: 2) { withAnimation(.snappy) { zoom = zoom > 1 ? 1 : 2.5 } }
                case .failed(let error):
                    ChatImageFallback(error: error) { attempt += 1 }
                        .frame(maxWidth: 320)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: "\(image.id):\(attempt)") { await load() }
    }

    private func load() async {
        if case .loaded = phase { return }
        phase = .loading
        guard let next = await loadedChatImage(image: image, session: session, agent: agent, client: model.client) else { return }
        phase = next
    }
}
