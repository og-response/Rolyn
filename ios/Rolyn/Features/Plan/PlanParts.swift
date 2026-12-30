import SwiftUI

struct PlanSectionHeader: View {
    let title: String
    var identifier = ""
    var onSeeAll: (() -> Void)?

    var body: some View {
        HStack(spacing: DS.Spacing.s) {
            Text(title)
                .foregroundStyle(DS.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let onSeeAll {
                Button {
                    HapticsEngine.shared.action()
                    onSeeAll()
                } label: {
                    Text("See all")
                        .foregroundStyle(DS.Colors.accent)
                        .frame(minWidth: DS.Size.iconButton, minHeight: DS.Size.iconButton, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -DS.Spacing.m)
                .accessibilityLabel("See all \(title.lowercased())")
                .accessibilityIdentifier(identifier)
            }
        }
        .font(DS.Font.role(.label))
        .lineLimit(1)
        .padding(.horizontal, DS.Spacing.m)
    }
}

struct PlanPrompt: View {
    enum Kind: String {
        case budget, payment, loan

        var title: String {
            switch self {
            case .budget: "Add a budget"
            case .payment: "Add a payment"
            case .loan: "Add a loan"
            }
        }

        var detail: String {
            switch self {
            case .budget: "A monthly limit for a category"
            case .payment: "Rent, a subscription, a bill"
            case .loan: "See when it ends"
            }
        }

        var icon: String {
            switch self {
            case .budget: "target"
            case .payment: "repeat"
            case .loan: "house.fill"
            }
        }
    }

    let kind: Kind
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Spacing.m) {
                Image(systemName: kind.icon)
                    .font(DS.Font.role(.headline))
                    .foregroundStyle(DS.Colors.accent)
                    .frame(width: DS.Size.rowIcon, height: DS.Size.rowIcon)
                    .background(DS.Colors.leafSoft, in: Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(kind.title)
                        .font(DS.Font.role(.body))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text(kind.detail)
                        .font(DS.Font.role(.caption))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
                Spacer(minLength: DS.Spacing.s)
                Image(systemName: "plus")
                    .font(DS.Font.role(.label))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .lineLimit(1)
            .padding(.horizontal, DS.Spacing.m)
            .frame(minHeight: DS.Size.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsPressable)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plan.prompt.\(kind.rawValue)")
    }
}

struct PlanEmpty: View {
    let onBudget: () -> Void
    let onPayment: () -> Void
    let onLoan: () -> Void

    var body: some View {
        VStack(spacing: DS.Spacing.l) {
            VStack(spacing: DS.Spacing.s) {
                Text("Nothing planned yet")
                    .font(DS.Font.role(.title))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text("Add what is coming to see what is left and what is still to pay.")
                    .font(DS.Font.role(.label).weight(.regular))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, DS.Spacing.l)
            .padding(.top, DS.Spacing.xl)

            VStack(spacing: 0) {
                PlanPrompt(kind: .budget, action: onBudget)
                PlanPrompt(kind: .payment, action: onPayment)
                PlanPrompt(kind: .loan, action: onLoan)
            }
            .padding(.vertical, DS.Spacing.s)
            .dsSurfaceCard()
        }
    }
}
