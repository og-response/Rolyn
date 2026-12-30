import SwiftUI

struct EntryNoteField: View {
    @Bindable var viewModel: AddTransactionViewModel
    let height: CGFloat

    var body: some View {
        HStack(spacing: DS.Spacing.s) {
            if let data = viewModel.merchantLogoData {
                CategoryAvatar(imageData: data, icon: "storefront", colorHex: 0x8E8E93, size: DS.Spacing.l)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Image(systemName: "text.alignleft")
                    .font(DS.Font.role(.label))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .frame(width: DS.Spacing.l)
                    .accessibilityHidden(true)
            }
            TextField(
                "",
                text: $viewModel.comment,
                prompt: Text("Note").foregroundStyle(DS.Colors.textTertiary)
            )
            .font(DS.Font.role(.body))
            .foregroundStyle(DS.Colors.textPrimary)
            .submitLabel(.done)
            .accessibilityLabel("Operation name")
            .accessibilityIdentifier("add.operationName")
        }
        .padding(.horizontal, DS.Spacing.m)
        .frame(height: max(height, DS.Size.iconButton))
        .dsSurface(in: Capsule(), fill: DS.Colors.keypadKey)
        .animation(DS.Motion.snappy, value: viewModel.merchantLogoData == nil)
        .task(id: viewModel.comment) {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await viewModel.refreshMerchantLogo()
            await viewModel.categorizeFromComment()
        }
    }
}
