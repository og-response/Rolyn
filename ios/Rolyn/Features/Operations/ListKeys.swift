import SwiftUI
import UIKit

struct ListKeys: UIViewRepresentable {
    enum Key: Equatable {
        case move(Int, extends: Bool)
        case open, toggle, delete, cancel, selectAll
    }

    let isActive: Bool
    let onKey: (Key) -> Void

    func makeUIView(context: Context) -> ListKeysView { ListKeysView() }

    func updateUIView(_ view: ListKeysView, context: Context) {
        view.onKey = onKey
        view.isActive = isActive
    }
}

final class ListKeysView: UIView {
    private static let keys: [(title: String, input: String, modifiers: UIKeyModifierFlags, key: ListKeys.Key)] = [
        ("Next", UIKeyCommand.inputDownArrow, [], .move(1, extends: false)),
        ("Previous", UIKeyCommand.inputUpArrow, [], .move(-1, extends: false)),
        ("Select Next", UIKeyCommand.inputDownArrow, .shift, .move(1, extends: true)),
        ("Select Previous", UIKeyCommand.inputUpArrow, .shift, .move(-1, extends: true)),
        ("Open", "\r", [], .open),
        ("Select", " ", [], .toggle),
        ("Delete", "\u{8}", [], .delete),
        ("Delete", UIKeyCommand.inputDelete, [], .delete),
        ("Cancel", UIKeyCommand.inputEscape, [], .cancel),
    ]

    var onKey: (ListKeys.Key) -> Void = { _ in }
    var isActive = false {
        didSet {
            if isActive != oldValue { updateResponder() }
        }
    }

    private lazy var commands = Self.keys.enumerated().map { index, item in
        let command = UIKeyCommand(
            title: item.title, action: #selector(press), input: item.input, modifierFlags: item.modifiers,
            propertyList: index
        )
        command.wantsPriorityOverSystemBehavior = true
        if case .move = item.key { command.repeatBehavior = .repeatable } else { command.repeatBehavior = .nonRepeatable }
        return command
    }

    override var canBecomeFirstResponder: Bool { isActive }
    override var keyCommands: [UIKeyCommand]? { isActive ? commands : nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateResponder()
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(press) || action == #selector(selectAll) ? isActive : super.canPerformAction(action, withSender: sender)
    }

    override func selectAll(_ sender: Any?) { onKey(.selectAll) }

    @objc private func press(_ command: UIKeyCommand) {
        guard let index = command.propertyList as? Int else { return }
        onKey(Self.keys[index].key)
    }

    private func updateResponder() {
        guard isActive else {
            resignFirstResponder()
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, isActive, window != nil else { return }
            becomeFirstResponder()
        }
    }
}

@MainActor
final class PressedModifiers {
    fileprivate var flags: UIKeyModifierFlags = []

    func take() -> UIKeyModifierFlags {
        defer { flags = [] }
        return flags
    }
}

struct ModifierReader: UIGestureRecognizerRepresentable {
    let pressed: PressedModifiers

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(pressed: pressed) }

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let recognizer = UITapGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private let pressed: PressedModifiers

        init(pressed: PressedModifiers) { self.pressed = pressed }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
            pressed.flags = event.modifierFlags
            return false
        }
    }
}
