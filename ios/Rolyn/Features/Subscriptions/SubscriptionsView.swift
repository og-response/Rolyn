import SwiftUI
import UIKit

struct SubscriptionsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: SubscriptionsViewModel
    @State private var showForm = false
    @State private var showsPaywall = false
    @State private var openSwipeRow: UUID?
    private let deps: AppDependencies
    private let isPushed: Bool

    init(deps: AppDependencies, isPushed: Bool = false) {
        self.deps = deps
        self.isPushed = isPushed
        _viewModel = State(initialValue: SubscriptionsViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            VStack(spacing: 0) {
                if !isPushed {
                    HStack {
                        CircleIconButton(systemName: "chevron.left", tint: DS.Colors.textPrimary) { dismiss() }
                            .accessibilityLabel("Back")
                            .accessibilityIdentifier("subscriptions.back")
                        Spacer()
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.vertical, 8)
                    .zIndex(1)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header
                        if viewModel.isEmpty {
                            emptyState
                        } else {
                            summaryCard
                            calendarCard
                            upcomingSection
                        }
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 4)
                    .padding(.bottom, 36)
                }
                .scrollIndicators(.hidden)
                .contentShape(Rectangle())
                .clipped()
            }
        }
        .sheet(isPresented: $showsPaywall) { ProPaywallView() }
        .sheet(isPresented: $showForm) {
            SubscriptionFormView(
                defaultCurrency: viewModel.draftCurrency,
                logos: deps.logoProvider()
            ) { name, money, cadence, date, logoData in
                Task { await viewModel.add(name: name, amount: money, cadence: cadence, nextChargeDate: date, logoData: logoData) }
            }
        }
        .task(id: deps.dataRevision) { await viewModel.loadRecurringCharges() }
        .alert("Subscriptions", isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })) {
            Button("OK", role: .cancel) { viewModel.errorMessage = nil }
        } message: { Text(viewModel.errorMessage ?? "") }
    }

    private func startCreate() {
        if viewModel.canAddRecurring { showForm = true } else { showsPaywall = true }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "repeat")
                .font(DS.Font.system(size: 34, weight: .semibold))
                .foregroundStyle(DS.Colors.textTertiary)
            Text("No subscriptions yet")
                .font(DS.Font.system(size: 18, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            Text("Add your recurring charges to see monthly cost, a calendar and what's next.")
                .font(DS.Font.system(size: 15))
                .foregroundStyle(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
            Button { startCreate() } label: {
                Text("Add subscription")
            }
            .buttonStyle(.dsPrimaryCompact)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }


    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("RECURRING")
                    .font(DS.Font.system(size: 12, weight: .semibold))
                    .tracking(1.6)
                    .foregroundStyle(DS.Colors.textTertiary)
                Text("Subscriptions")
                    .font(DS.Font.system(size: 34, weight: .bold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            circleButton(systemName: "plus") { startCreate() }
                .accessibilityLabel("New subscription")
        }
    }

    private func circleButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(DS.Font.system(size: DS.Size.iconGlyph, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(width: DS.Size.iconButton, height: DS.Size.iconButton)
                .dsSurfaceCircle()
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }


    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("MONTHLY COST")
                .font(DS.Font.system(size: 12, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(DS.Colors.textTertiary)

            bigCost

            HStack(spacing: 12) {
                statPill(title: "Active", value: "\(viewModel.activeCount)")
                statPill(title: "Per year", value: viewModel.perYearText)
            }

            if let next = viewModel.next {
                nextChargeRow(next)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurfaceCard(cornerRadius: DS.Radius.hero)
    }

    private var bigCost: some View {
        let parts = Self.splitAmount(viewModel.monthlyCostText)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(parts.0)
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(parts.1)
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            .font(DS.Font.system(size: 52, weight: .bold))
            .minimumScaleFactor(0.6)
            .lineLimit(1)
            if viewModel.hasMixedCurrencies {
                Text("Totals shown in \(viewModel.primaryCurrency.code)")
                    .font(DS.Font.system(size: 12))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
        }
    }

    private static func splitAmount(_ text: String) -> (String, String) {
        if let range = text.range(of: #"[.,]\d"#, options: .regularExpression) {
            return (String(text[..<range.lowerBound]), String(text[range.lowerBound...]))
        }
        return (text, "")
    }

    private func statPill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(DS.Font.system(size: 13))
                .foregroundStyle(DS.Colors.textSecondary)
            Text(value)
                .font(DS.Font.system(size: 20, weight: .bold))
                .foregroundStyle(DS.Colors.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .fill(DS.Colors.textPrimary.opacity(0.06))
        )
    }

    private func nextChargeRow(_ subscription: Subscription) -> some View {
        HStack(spacing: 12) {
            avatar(subscription, size: 40)
            Text("Next charge: ")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
            + Text(subscription.name)
                .font(DS.Font.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            + Text(" \(viewModel.relativeLabel(subscription).lowercased())")
                .font(DS.Font.system(size: 14))
                .foregroundStyle(DS.Colors.textSecondary)
            Spacer(minLength: 8)
            Text("−" + viewModel.amountText(subscription))
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                .fill(Color(hex: subscription.colorHex).opacity(0.14))
        )
    }


    private var calendarCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text(viewModel.monthTitle)
                    .font(DS.Font.system(size: 19, weight: .bold))
                    .foregroundStyle(DS.Colors.textPrimary)
                monthArrow("chevron.left") { viewModel.prevMonth() }
                monthArrow("chevron.right") { viewModel.nextMonth() }
                Spacer()
                Text("\(viewModel.chargeCount) charge\(viewModel.chargeCount == 1 ? "" : "s")")
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.textSecondary)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 12) {
                ForEach(Array(viewModel.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(DS.Font.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                ForEach(Array(viewModel.calendarCells.enumerated()), id: \.offset) { _, day in
                    if let day {
                        dayCell(day)
                    } else {
                        Color.clear.frame(height: 34)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsSurfaceCard(cornerRadius: DS.Radius.hero)
    }

    private func dayCell(_ day: Int) -> some View {
        let isToday = viewModel.isToday(day)
        let dots = viewModel.dotColors(forDay: day)
        return VStack(spacing: 4) {
            ZStack {
                if isToday {
                    Circle()
                        .fill(LinearGradient(
                            colors: [Color(hex: 0x3E8BFF), Color(hex: 0x8A7BF0)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                        .frame(width: 30, height: 30)
                }
                Text("\(day)")
                    .font(DS.Font.system(size: 15, weight: isToday ? .bold : .medium))
                    .foregroundStyle(isToday ? .white : DS.Colors.textPrimary)
            }
            .frame(height: 30)

            HStack(spacing: 3) {
                ForEach(Array(dots.enumerated()), id: \.offset) { _, hex in
                    Circle().fill(Color(hex: hex)).frame(width: 5, height: 5)
                }
            }
            .frame(height: 6)
        }
    }


    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Upcoming charges")
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(Array(viewModel.upcoming.enumerated()), id: \.element.id) { index, subscription in
                    if index > 0 {
                        DS.Colors.separator.frame(height: 1).padding(.leading, 70)
                    }
                    if viewModel.canDelete(subscription) {
                        SwipeToDeleteRow(
                            rowID: subscription.id,
                            openRow: $openSwipeRow,
                            onDelete: {
                                await viewModel.delete(subscription.id)
                            }
                        ) {
                            upcomingRow(subscription)
                        }
                    } else {
                        upcomingRow(subscription)
                    }
                }
            }
            .dsSurfaceCard(cornerRadius: DS.Radius.hero)
        }
    }

    private func upcomingRow(_ subscription: Subscription) -> some View {
        let isTomorrow = viewModel.relativeLabel(subscription) == "Tomorrow"
        return HStack(spacing: 14) {
            avatar(subscription, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(subscription.name)
                    .font(DS.Font.system(size: 17, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(viewModel.detailLine(subscription))
                    .font(DS.Font.system(size: 14))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text("−" + viewModel.amountText(subscription))
                    .font(DS.Font.system(size: 17, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(viewModel.relativeLabel(subscription))
                    .font(DS.Font.system(size: 14, weight: isTomorrow ? .semibold : .regular))
                    .foregroundStyle(isTomorrow ? DS.Colors.Icon.orange : DS.Colors.textTertiary)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 68)
    }


    @ViewBuilder
    private func avatar(_ subscription: Subscription, size: CGFloat) -> some View {
        if let data = subscription.logoData, let image = UIImage(data: data) {
            BrandLogoTile(image: image, side: size, cornerRadius: size / 2)
        } else {
            let color = Color(hex: subscription.colorHex)
            Text(subscription.monogram)
                .font(DS.Font.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: size, height: size)
                .background(Circle().fill(color.opacity(0.22)))
        }
    }

    private func monthArrow(_ systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
                .frame(width: 32, height: DS.Size.iconButton)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
