import SwiftUI
#if targetEnvironment(macCatalyst)
import UniformTypeIdentifiers
import UIKit
#else
import VisionKit
#endif

/// The system document camera — edge detection, perspective correction and
/// multi-page capture, all for free. It returns the deskewed pages; OCR is a
/// separate step so the recogniser sees a clean, flattened image.
///
/// Mac Catalyst has no document camera, so the same `CGImage` hand-off is fed
/// from a user-chosen photo instead.
struct DocumentScannerView: View {
    var onFinish: ([CGImage]) -> Void
    var onCancel: () -> Void
    var onError: (Error) -> Void

    var body: some View {
        #if targetEnvironment(macCatalyst)
        ReceiptFilePickerView(onFinish: onFinish, onCancel: onCancel, onError: onError)
        #else
        DocumentCameraRepresentable(onFinish: onFinish, onCancel: onCancel, onError: onError)
        #endif
    }
}

#if targetEnvironment(macCatalyst)
private struct ReceiptFilePickerView: View {
    var onFinish: ([CGImage]) -> Void
    var onCancel: () -> Void
    var onError: (Error) -> Void

    @State private var showPicker = false

    var body: some View {
        ZStack {
            DS.Colors.background.ignoresSafeArea()
            VStack(spacing: 20) {
                Image(systemName: "doc.text.viewfinder")
                    .font(DS.Font.system(size: 44, weight: .regular))
                    .foregroundStyle(DS.Colors.textTertiary)

                VStack(spacing: 6) {
                    Text("Choose a receipt photo")
                        .font(DS.Font.system(size: 18, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text("Mac has no document camera, so Rolyn reads a photo or scan you already have.")
                        .font(DS.Font.system(size: 14))
                        .foregroundStyle(DS.Colors.textTertiary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 40)

                Button {
                    showPicker = true
                } label: {
                    Text("Open…")
                        .font(DS.Font.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .padding(.horizontal, 28)
                        .frame(height: DS.Size.secondaryButton)
                        .dsGlassCapsule(interactive: false, tint: DS.Colors.leafSoft)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open receipt image")

                Button("Cancel", action: onCancel)
                    .font(DS.Font.system(size: 15, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .buttonStyle(.plain)
            }
        }
        .fileImporter(
            isPresented: $showPicker,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                do {
                    onFinish(try Self.images(from: urls))
                } catch {
                    onError(error)
                }
            case .failure(let error):
                onError(error)
            }
        }
    }

    private static func images(from urls: [URL]) throws -> [CGImage] {
        var images: [CGImage] = []
        for url in urls {
            guard url.startAccessingSecurityScopedResource() else { continue }
            defer { url.stopAccessingSecurityScopedResource() }
            guard let data = try? Data(contentsOf: url),
                  let image = UIImage(data: data),
                  let cgImage = image.cgImage else { continue }
            images.append(cgImage)
        }
        guard !images.isEmpty else { throw ReceiptFileError.unreadable }
        return images
    }
}

private enum ReceiptFileError: LocalizedError {
    case unreadable
    var errorDescription: String? { "Couldn't open that image" }
}
#else
private struct DocumentCameraRepresentable: UIViewControllerRepresentable {
    var onFinish: ([CGImage]) -> Void
    var onCancel: () -> Void
    var onError: (Error) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, @MainActor VNDocumentCameraViewControllerDelegate {
        private let parent: DocumentCameraRepresentable

        init(_ parent: DocumentCameraRepresentable) { self.parent = parent }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            let pages = (0..<scan.pageCount).compactMap { scan.imageOfPage(at: $0).cgImage }
            parent.onFinish(pages)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.onCancel()
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFailWithError error: Error
        ) {
            parent.onError(error)
        }
    }
}
#endif
