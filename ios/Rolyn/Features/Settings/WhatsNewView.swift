import SwiftUI

struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                ForEach(AppInfo.changes) { change in
                    row(change)
                }
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 20)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .presentationDetents([.fraction(0.7), .large])
        .presentationDragIndicator(.hidden)
        .presentationBackground { AuraBackground() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Image(systemName: "star.fill")
                        .font(DS.Font.system(size: 18, weight: .semibold))
                        .foregroundStyle(DS.Colors.accent)
                    Text("What's New?")
                        .font(DS.Font.system(size: 22, weight: .bold))
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                Text(AppInfo.versionLine)
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Spacer(minLength: 0)
            CircleIconButton(systemName: "xmark", tint: DS.Colors.textPrimary) { dismiss() }
                .accessibilityLabel("Close")
        }
    }

    private func row(_ change: AppInfo.Change) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: change.icon)
                .font(DS.Font.system(size: 18, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(change.title)
                    .font(DS.Font.system(size: 16, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(change.detail)
                    .font(DS.Font.system(size: 13.5))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
