import SwiftUI

struct NextPaymentCard: View {
    let payment: HomeViewModel.NextPayment
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: DS.Spacing.s) {
            HomeSectionHeader(title: "Next payment", detail: payment.laterText)

            Button {
                HapticsEngine.shared.action()
                onOpen()
            } label: {
                HomeRow(
                    title: payment.title,
                    subtitle: payment.dateText,
                    amountText: payment.amountText,
                    amountColor: DS.Colors.textPrimary
                ) {
                    CategoryAvatar(
                        imageData: payment.imageData,
                        icon: payment.iconSymbol,
                        colorHex: payment.iconColorHex,
                        size: DS.Size.rowIcon
                    )
                }
                .dsSurfaceCard()
            }
            .buttonStyle(.dsPressable)
            .accessibilityHint("Opens your payments")
            .accessibilityIdentifier("home.nextPayment")
        }
        .padding(.horizontal, DS.Spacing.margin)
    }
}

struct HomeSectionHeader: View {
    let title: String
    var detail: String = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.s) {
            Text(title)
                .font(DS.Font.role(.label))
                .foregroundStyle(DS.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !detail.isEmpty {
                Text(detail)
                    .font(DS.Font.role(.caption))
                    .monospacedDigit()
                    .foregroundStyle(DS.Colors.textSecondary)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, DS.Spacing.m)
    }
}

struct HomeRow<Icon: View>: View {
    let title: String
    let subtitle: String
    let amountText: String
    let amountColor: Color
    var amountNote: String = ""
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: DS.Spacing.m) {
            icon
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(DS.Font.role(.body))
                    .foregroundStyle(DS.Colors.textPrimary)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(DS.Font.role(.caption))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }
            .minimumScaleFactor(0.8)
            Spacer(minLength: DS.Spacing.s)
            VStack(alignment: .trailing, spacing: 0) {
                Text(amountText)
                    .font(DS.Font.role(.amount))
                    .monospacedDigit()
                    .foregroundStyle(amountColor)
                if !amountNote.isEmpty {
                    Text(amountNote)
                        .font(DS.Font.role(.caption))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }
            .layoutPriority(1)
        }
        .lineLimit(1)
        .padding(.horizontal, DS.Spacing.m)
        .frame(minHeight: DS.Size.row)
        .contentShape(Rectangle())
    }
}
