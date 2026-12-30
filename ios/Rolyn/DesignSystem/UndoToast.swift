import SwiftUI

struct UndoPrompt: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let undo: () async -> Void

    init(title: String, undo: @escaping () async -> Void) {
        self.title = title
        self.undo = undo
    }

    static func == (lhs: UndoPrompt, rhs: UndoPrompt) -> Bool { lhs.id == rhs.id }
}

private struct UndoToastModifier: ViewModifier {
    @Binding var prompt: UndoPrompt?
    let bottomPadding: CGFloat

    private let lifetime: Duration = .seconds(3)

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let prompt {
                    toast(prompt)
                        .padding(.horizontal, DS.Spacing.margin)
                        .padding(.bottom, bottomPadding)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(DS.Motion.spring, value: prompt)
            .task(id: prompt?.id) {
                guard prompt != nil else { return }
                try? await Task.sleep(for: lifetime)
                guard !Task.isCancelled else { return }
                prompt = nil
            }
    }

    private func toast(_ prompt: UndoPrompt) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "trash.fill")
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.spent)
            Text(prompt.title)
                .font(DS.Font.system(size: 15.5, weight: .medium))
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button {
                self.prompt = nil
                HapticsEngine.shared.keyTap()
                Task { await prompt.undo() }
            } label: {
                Text("Undo")
                    .font(DS.Font.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(DS.Colors.accent)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .dsGlassCapsule(interactive: true, tint: DS.Colors.leafSoft)
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .frame(height: 56)
        .dsSurfaceCapsule()
    }
}

extension View {
    func undoToast(_ prompt: Binding<UndoPrompt?>, bottomPadding: CGFloat = 24) -> some View {
        modifier(UndoToastModifier(prompt: prompt, bottomPadding: bottomPadding))
    }
}
