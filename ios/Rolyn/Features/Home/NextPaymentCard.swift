import SwiftUI

struct NextPaymentCard: View {
    let payment: HomeViewModel.NextPayment
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 8) {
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
        HStack(spacing: 8) {
            Text(title)
                .font(DS.Font.system(size: 14, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !detail.isEmpty {
                Text(detail)
                    .font(DS.Font.system(size: 14, weight: .medium))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(DS.Colors.textTertiary)
        .lineLimit(1)
        .padding(.horizontal, 6)
    }
}

struct HomeRow<Icon: View>: View {
    let title: String
    let subtitle: String
    let amountText: String
    let amountColor: Color
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(DS.Font.system(size: 16, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }
            Spacer(minLength: 8)
            Text(amountText)
                .font(DS.Font.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(amountColor)
                .layoutPriority(1)
        }
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }
}
