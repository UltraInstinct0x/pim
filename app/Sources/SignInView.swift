import SwiftUI
import VisionKit

struct SignInView: View {
    @Environment(AppModel.self) private var model
    var onAdded: () -> Void = {}
    @State private var link = ""
    @State private var error: String?
    @State private var busy = false
    @State private var scans = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                AppMark(size: 64).padding(.top, 72)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Use Pi Roam from your iPhone").font(.pi(.largeTitle).weight(.medium))
                    Text("Pim, an unofficial app").foregroundStyle(.secondary)
                }
                Text("To sign in, open Pi Roam on your computer, go to **Your settings**, then **Sign-ins and security**, and choose **Sign in another device**. Scan the code it shows, or paste its link.")
                    .foregroundStyle(.secondary)
                if DataScannerViewController.isSupported {
                    Button { scans = true } label: {
                        Label("Scan code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Color(.systemBackground))
                }
                HStack {
                    TextField("Sign-in link", text: $link)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { signIn(link) }
                    if busy {
                        ProgressView()
                    } else {
                        Button("Sign in") { signIn(link) }.disabled(link.isEmpty)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
                if let error { Notice(text: error) }
            }
            .padding(.horizontal, 24)
        }
        .tint(.primary)
        .sheet(isPresented: $scans) {
            CodeScanner { code in
                scans = false
                signIn(code)
            }
            .ignoresSafeArea()
        }
    }

    private func signIn(_ link: String) {
        guard !busy else { return }
        Task {
            busy = true
            defer { busy = false }
            do {
                error = nil
                try await model.signIn(link: link)
                onAdded()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct AccountView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(SessionsModel.self) private var host
    @State private var asks = false
    /// A session was started from here.
    let onStarted: (String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                NavigationLink("Machines", value: 0)
                LabeledContent("Pi", value: host.label)
                Button("Sign out", role: .destructive) { asks = true }
                    .confirmationDialog("Sign out of this Pi?", isPresented: $asks, titleVisibility: .visible) {
                        Button("Sign out", role: .destructive) { dismiss(); model.remove(host) }
                    }
                Section {} footer: {
                    Text("Pim is an unofficial app for Pi Roam, which is made by Earendil. It isn’t made or endorsed by them.")
                }
            }
            .navigationDestination(for: Int.self) { _ in
                MachinesView { id in
                    dismiss()
                    onStarted(id)
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The camera, answering the first QR code it reads.
struct CodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    final class Coordinator: DataScannerViewControllerDelegate {
        private var onCode: ((String) -> Void)?

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in added {
                guard let text = code.payloadStringValue, let onCode else { continue }
                self.onCode = nil
                scanner.stopScanning()
                onCode(text)
                return
            }
        }
    }
}
