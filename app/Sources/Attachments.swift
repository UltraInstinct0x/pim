import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A file picked for the next message, kept on the phone until it is sent.
nonisolated struct Attachment: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let data: Data
    /// What it looks like, for a picture.
    let preview: UIImage?

    /// The most one message carries, and the largest file taken.
    static let max = 5
    static let bytesMax = 50 * 1024 * 1024

    /// A picture as a JPEG small enough to send at once and sharp enough to read a screenshot's text.
    @concurrent
    static func picture(_ data: Data, name: String) async throws -> Attachment {
        guard let image = UIImage(data: data) else { throw PiError.refused("This picture can’t be read.") }
        let scale = min(1, 2400 / Swift.max(image.size.width * image.scale, image.size.height * image.scale))
        let size = CGSize(width: image.size.width * image.scale * scale, height: image.size.height * image.scale * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let drawn = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = drawn.jpegData(compressionQuality: 0.9) else { throw PiError.refused("This picture can’t be read.") }
        let preview = await drawn.byPreparingThumbnail(ofSize: CGSize(width: size.width / size.height * 480, height: 480))
        return Attachment(name: name + ".jpg", data: jpeg, preview: preview ?? drawn)
    }

    @concurrent
    static func file(_ url: URL) async throws -> Attachment {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        guard (values.fileSize ?? 0) <= bytesMax else { throw PiError.refused("\(url.lastPathComponent) is larger than 50 MB.") }
        let data = try Data(contentsOf: url)
        if values.contentType?.conforms(to: .image) == true {
            return try await picture(data, name: url.deletingPathExtension().lastPathComponent)
        }
        return Attachment(name: url.lastPathComponent, data: data, preview: nil)
    }
}

extension [Attachment] {
    /// Lands each in the session, in order.
    func upload(to session: String, _ client: PiClient) async throws -> [SentFile] {
        var landed: [SentFile] = []
        for file in self { landed.append(try await client.upload(file.data, name: file.name, to: session)) }
        return landed
    }
}

/// The message box's +: screenshots first, as they are what feedback is made of.
struct AttachMenu: View {
    @Binding var files: [Attachment]
    @Binding var error: String?
    @State private var picks: PHPickerFilter?
    @State private var showsPicker = false
    @State private var showsFiles = false
    @State private var showsCamera = false
    @State private var chosen: [PhotosPickerItem] = []
    @State private var loading = false

    private var room: Int { Attachment.max - files.count }

    var body: some View {
        Menu {
            Button("Screenshots", systemImage: "camera.viewfinder") { pick(.screenshots) }
            Button("Photos", systemImage: "photo.on.rectangle") { pick(.images) }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button("Camera", systemImage: "camera") { showsCamera = true }
            }
            Button("Files", systemImage: "doc") { showsFiles = true }
            if UIPasteboard.general.hasImages {
                Button("Paste picture", systemImage: "doc.on.clipboard") {
                    guard let data = UIPasteboard.general.image?.pngData() else { return }
                    add { [try await .picture(data, name: "Pasted")] }
                }
            }
        } label: {
            Group {
                if loading { ProgressView() } else { Image(systemName: "plus").font(.pi(.body).weight(.medium)) }
            }
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .disabled(room == 0 || loading)
        .accessibilityLabel("Attach")
        .photosPicker(isPresented: $showsPicker, selection: $chosen, maxSelectionCount: max(room, 1), matching: picks)
        .onChange(of: chosen) { _, items in
            guard !items.isEmpty else { return }
            chosen = []
            let name = picks == .screenshots ? "Screenshot" : "Photo"
            add {
                var added: [Attachment] = []
                for item in items {
                    guard let data = try await item.loadTransferable(type: Data.self) else { continue }
                    added.append(try await .picture(data, name: name))
                }
                return added
            }
        }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            add {
                var added: [Attachment] = []
                for url in try result.get() { added.append(try await .file(url)) }
                return added
            }
        }
        .fullScreenCover(isPresented: $showsCamera) {
            Camera { image in
                showsCamera = false
                guard let data = image?.jpegData(compressionQuality: 1) else { return }
                add { [try await .picture(data, name: "Photo")] }
            }
            .ignoresSafeArea()
        }
    }

    private func pick(_ filter: PHPickerFilter) {
        picks = filter
        showsPicker = true
    }

    private func add(_ load: @escaping () async throws -> [Attachment]) {
        Task {
            loading = true
            defer { loading = false }
            do {
                error = nil
                let added = try await load()
                if added.count > room { error = "A message takes \(Attachment.max) files at most." }
                files += added.prefix(room)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// What goes with the message being written, each with a way to take it off.
struct AttachmentStrip: View {
    @Binding var files: [Attachment]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(files) { file in
                    AttachmentThumb(file: file, size: 72)
                        .overlay(alignment: .topTrailing) {
                            Button { withAnimation(.snappy) { files.removeAll { $0.id == file.id } } } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.65))
                                    .font(.pi(.title3))
                                    .frame(width: 40, height: 40, alignment: .topTrailing)
                                    .padding(4)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove \(file.name)")
                        }
                }
            }
            .padding(6)
        }
        .scrollIndicators(.hidden)
    }
}

struct AttachmentThumb: View {
    let file: Attachment
    let size: CGFloat

    var body: some View {
        if let preview = file.preview {
            Image(uiImage: preview).resizable().scaledToFill()
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: 12))
                .accessibilityLabel(file.name)
        } else {
            FileChip(name: file.name)
        }
    }
}

struct FileChip: View {
    let name: String

    var body: some View {
        Label(name, systemImage: "doc")
            .font(.pi(.subheadline))
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: 220)
            .fixedSize(horizontal: true, vertical: false)
            .background(.fill.tertiary, in: .rect(cornerRadius: 12))
    }
}

/// A sent file in the transcript: a picture, opened large by a tap, or its name.
struct SentFileView: View {
    let file: SentFile
    let session: String
    @Environment(SessionsModel.self) private var model
    @State private var image: UIImage?
    @State private var failed = false
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if file.isImage, !failed {
                Button { isOpen = image != nil } label: {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxWidth: 220, maxHeight: 280)
                            .clipShape(.rect(cornerRadius: 14))
                    } else {
                        RoundedRectangle(cornerRadius: 14).fill(.fill.tertiary).frame(width: 130, height: 200).overlay { ProgressView() }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Picture \(file.name)")
            } else {
                FileChip(name: file.name)
            }
            if file.opened == false {
                Text("Pi couldn’t open this file.").font(.pi(.footnote)).foregroundStyle(.red)
            }
        }
        .task(id: file.path) { await load() }
        .fullScreenCover(isPresented: $isOpen) { if let image { PictureView(image: image) { isOpen = false } } }
    }

    private func load() async {
        guard file.isImage, image == nil else { return }
        let key = "\(model.id):\(session):\(file.machine):\(file.path)" as NSString
        if let kept = Pictures.kept.object(forKey: key) { return image = kept }
        do {
            guard let loaded = UIImage(data: try await model.client.download(file, from: session)) else { return failed = true }
            Pictures.kept.setObject(loaded, forKey: key)
            image = loaded
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// The pictures loaded, until the system wants the memory: a list's rows come and go as it scrolls.
enum Pictures {
    static let kept = NSCache<NSString, UIImage>()
}

/// A picture on the whole screen: pinch or double-tap to zoom.
struct PictureView: View {
    let image: UIImage
    let onClose: () -> Void
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        NavigationStack {
            GeometryReader { screen in
                ScrollView(zoom > 1 ? [.horizontal, .vertical] : []) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(width: screen.size.width * zoom * pinch, height: screen.size.height * zoom * pinch)
                }
                .gesture(MagnifyGesture()
                    .updating($pinch) { value, pinch, _ in pinch = value.magnification }
                    .onEnded { zoom = min(max(zoom * $0.magnification, 1), 5) })
                .onTapGesture(count: 2) { withAnimation(.snappy) { zoom = zoom > 1 ? 1 : 2.5 } }
            }
            .background(.black)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark", action: onClose) }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview("Picture", image: Image(uiImage: image)))
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// The system's camera, for one photo; `nil` when cancelled.
struct Camera: UIViewControllerRepresentable {
    let onPhoto: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPhoto: onPhoto) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onPhoto: (UIImage?) -> Void
        init(onPhoto: @escaping (UIImage?) -> Void) { self.onPhoto = onPhoto }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onPhoto(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onPhoto(nil) }
    }
}
