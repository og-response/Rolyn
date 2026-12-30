import SwiftUI

struct EntryMetrics: Equatable {
    static let categories = DS.Size.wheelTile + DS.Spacing.xs + DS.Spacing.m
    private static let roomyHeight: CGFloat = 712

    let key: CGFloat
    let save: CGFloat
    let saveGap: CGFloat

    init(height: CGFloat) {
        let isRoomy = height >= Self.roomyHeight
        key = isRoomy ? DS.Size.key : DS.Size.compactKey
        save = isRoomy ? DS.Size.primaryButton : DS.Size.secondaryButton
        saveGap = isRoomy ? DS.Spacing.m : DS.Spacing.s
    }

    var belowNote: CGFloat { key * 4 + DS.Spacing.s * 4 + save + saveGap * 2 }
}

struct EntryLayout<Content: View>: View {
    @ViewBuilder let content: (EntryMetrics) -> Content

    var body: some View {
        GeometryReader { visible in
            GeometryReader { full in
                let metrics = EntryMetrics(height: full.size.height)
                let covered = visible.safeAreaInsets.bottom - full.safeAreaInsets.bottom
                content(metrics)
                    .frame(width: full.size.width, height: full.size.height)
                    .offset(y: -max(0, covered - metrics.belowNote + DS.Spacing.s))
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
    }
}

struct EntryBackdrop: View {
    let viewModel: AddTransactionViewModel

    var body: some View {
        AmbientLight(color: light)
            .animation(DS.Motion.appear, value: viewModel.categoryLightHex)
            .animation(DS.Motion.appear, value: viewModel.kind)
            .contentShape(Rectangle())
            .onTapGesture(perform: Self.endEditing)
    }

    static func endEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var light: Color {
        if let hex = viewModel.categoryLightHex { return Color(hex: hex) }
        return switch viewModel.kind {
        case .expense: DS.Colors.accent
        case .income: DS.Colors.green
        case .transfer: DS.Colors.blue
        }
    }
}

struct EntryIconButton: View {
    let systemName: String
    let label: String
    let identifier: String
    var tint: Color = DS.Colors.textPrimary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(DS.Font.system(size: DS.Size.iconGlyph, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
                .contentShape(Circle())
                .dsControlGlass(in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}
