import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ApplePayShortcutInstaller: UIViewControllerRepresentable {
    let url: URL
    let onFailure: (String) -> Void
    let onHandoff: () -> Void
    var instructions = "Choose Shortcuts, then tap Add Shortcut. The payment fields are ready. Enable the automation in Shortcuts to finish setup."
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> InstallerViewController {
        InstallerViewController(url: url, instructions: instructions, onFailure: onFailure, onHandoff: onHandoff) {
            dismiss()
        }
    }

    func updateUIViewController(_ controller: InstallerViewController, context: Context) {}

    final class InstallerViewController: UIViewController, UIDocumentInteractionControllerDelegate {
        private let document: UIDocumentInteractionController
        private let instructionText: String
        private let onFailure: (String) -> Void
        private let onHandoff: () -> Void
        private let onClose: () -> Void
        private var didPresentMenu = false
        private var didSendToShortcuts = false
        private let chooseButton = UIButton(type: .system)

        init(url: URL, instructions: String, onFailure: @escaping (String) -> Void,
             onHandoff: @escaping () -> Void, onClose: @escaping () -> Void) {
            document = UIDocumentInteractionController(url: url)
            instructionText = instructions
            self.onFailure = onFailure
            self.onHandoff = onHandoff
            self.onClose = onClose
            super.init(nibName: nil, bundle: nil)
            document.delegate = self
            document.uti = UTType(filenameExtension: "shortcut")?.identifier ?? "com.apple.shortcut"
            document.name = url.deletingPathExtension().lastPathComponent
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .systemBackground
            let title = UILabel()
            title.text = "Add \(document.name ?? "Rolyn shortcut")"
            title.font = .preferredFont(forTextStyle: .title2)
            title.adjustsFontForContentSizeCategory = true
            title.textAlignment = .center
            let instructions = UILabel()
            instructions.text = instructionText
            instructions.font = .preferredFont(forTextStyle: .body)
            instructions.adjustsFontForContentSizeCategory = true
            instructions.numberOfLines = 0
            instructions.textAlignment = .center
            var configuration = UIButton.Configuration.filled()
            configuration.title = "Choose Shortcuts"
            chooseButton.configuration = configuration
            chooseButton.addTarget(self, action: #selector(presentMenu), for: .touchUpInside)
            let close = UIButton(type: .system)
            close.setTitle("Close", for: .normal)
            close.addTarget(self, action: #selector(closeSheet), for: .touchUpInside)
            let stack = UIStackView(arrangedSubviews: [title, instructions, chooseButton, close])
            stack.axis = .vertical
            stack.spacing = 20
            stack.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
                stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
                stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor)
            ])
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !didPresentMenu else { return }
            didPresentMenu = true
            presentMenu()
        }

        @objc private func presentMenu() {
            guard view.window != nil else { return }
            if !document.presentOpenInMenu(from: chooseButton.bounds, in: chooseButton, animated: true) {
                onFailure("Shortcuts is not available to open this file. Install Shortcuts from the App Store, then try again.")
                onClose()
            }
        }

        @objc private func closeSheet() {
            document.dismissMenu(animated: false)
            onClose()
        }

        func documentInteractionController(_ controller: UIDocumentInteractionController,
                                           didEndSendingToApplication application: String?) {
            guard application == "com.apple.shortcuts", !didSendToShortcuts else { return }
            didSendToShortcuts = true
            onHandoff()
            onClose()
        }
    }
}
