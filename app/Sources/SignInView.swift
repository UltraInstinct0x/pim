import SwiftUI
import VisionKit

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @State private var link = ""
    @State private var error: String?
    @State private var busy = false
    @State private var scans = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Mark(size: 56).padding(.top, 72)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pi Roam on your iPhone").font(.pi(.title).weight(.semibold))
                    Text("An unofficial app").foregroundStyle(Theme.muted)
                }
                Text("To sign in, open Pi Roam on your computer, go to **Your settings**, then **Sign-ins and security**, and choose **Sign in another device**. Scan the code it shows, or paste its link.")
                    .foregroundStyle(Theme.muted)
                if DataScannerViewController.isSupported {
                    Button { scans = true } label: {
                        Label("Scan code", systemImage: "qrcode.viewfinder")
                            .fontWeight(.medium)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Color(red: 42 / 255, green: 101 / 255, blue: 129 / 255), in: .rect(cornerRadius: Theme.corner))
                    }
                    .buttonStyle(.plain)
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
                .background(Theme.fill, in: .rect(cornerRadius: Theme.corner))
                .outlined(Theme.edge)
                if let error { Notice(text: error) }
            }
            .padding(.horizontal, 24)
        }
        .background(Theme.canvas.ignoresSafeArea())
        .foregroundStyle(Theme.text)
        .tint(Theme.link)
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
            } catch {
                self.error = error.localizedDescription
            }
        }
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
