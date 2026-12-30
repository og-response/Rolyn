import SwiftUI

/// What the Statistics screen is narrowed to. A draft editor, not a live one:
/// an account change costs a reload, so the sheet collects the whole answer and
/// hands it over once. `PeriodPickerSheet` is the shape being followed — the same
/// cards, the same 68pt rows, the same checkmark circle.
struct StatisticsFilterSheet: View {
    let accounts: [StatisticsViewModel.FilterOption]
    let categories: [StatisticsViewModel.FilterOption]
    let amounts: [StatisticsViewModel.MinAmountOption]
    let onApply: (StatsFilter) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var accountIds: Set<UUID>?
    @State private var categoryIds: Set<UUID>?
    @State private var minAmountMinor: Int?

    init(
        accounts: [StatisticsViewModel.FilterOption],
        categories: [StatisticsViewModel.FilterOption],
        amounts: [StatisticsViewModel.MinAmountOption],
        current: StatsFilter,
        onApply: @escaping (StatsFilter) -> Void
    ) {
        self.accounts = accounts
        self.categories = categories
        self.amounts = amounts
        self.onApply = onApply
        _accountIds = State(initialValue: current.accountIds)
        _categoryIds = State(initialValue: current.categoryIds)
        _minAmountMinor = State(initialValue: current.minAmountMinor)
    }

    private var draft: StatsFilter {
        StatsFilter(
            accountIds: accountIds,
            categoryIds: categoryIds,
            minAmountMinor: minAmountMinor
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(spacing: 26) {
                        // A scope of one account has nothing to choose between,
                        // so the section is absent rather than a list of one.
                        if accounts.count > 1 {
                            section("Accounts") { accountsCard }
                        }
                        section("Categories") { categoriesCard }
                        section("Minimum amount") { amountsCard }
                        resetButton
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .sheetCloseButton()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        onApply(draft)
                        dismiss()
                    }
                    .tint(DS.Colors.accent)
                }
            }
        }
    }

    // MARK: - Sections

    private func section<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textTertiary)
                .padding(.leading, 4)
            content()
        }
    }

    private var accountsCard: some View {
        VStack(spacing: 0) {
            row(title: "All accounts", isSelected: accountIds == nil) { accountIds = nil }
            ForEach(accounts) { option in
                separator
                row(
                    option: option,
                    isSelected: accountIds?.contains(option.id) ?? true
                ) {
                    accountIds = Self.toggled(option.id, in: accountIds, all: accounts)
                }
            }
        }
        .solidCard()
    }

    private var categoriesCard: some View {
        VStack(spacing: 0) {
            row(title: "All categories", isSelected: categoryIds == nil) { categoryIds = nil }
            ForEach(categories) { option in
                separator
                row(
                    option: option,
                    isSelected: categoryIds?.contains(option.id) ?? true
                ) {
                    categoryIds = Self.toggled(option.id, in: categoryIds, all: categories)
                }
            }
        }
        .solidCard()
    }

    private var amountsCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(amounts.enumerated()), id: \.element.id) { index, option in
                if index > 0 { separator }
                row(
                    title: option.title,
                    isSelected: (minAmountMinor ?? 0) == option.minor
                ) {
                    minAmountMinor = option.minor == 0 ? nil : option.minor
                }
            }
        }
        .solidCard()
    }

    private var resetButton: some View {
        Button {
            HapticsEngine.shared.keyTap()
            accountIds = nil
            categoryIds = nil
            minAmountMinor = nil
        } label: {
            Text("Reset all filters")
                .font(DS.Font.system(size: 16, weight: .semibold))
                .foregroundStyle(draft.isActive ? DS.Colors.spent : DS.Colors.textDisabled)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Capsule().fill(DS.Colors.card))
                .overlay(Capsule().strokeBorder(DS.Colors.separator.opacity(0.5), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!draft.isActive)
    }

    // MARK: - Rows

    /// Deselecting from "all" starts at everything-but-this rather than at
    /// nothing: unchecking one row should remove one row. Back to the full set
    /// is `nil` again, which is what the folds read as "do not narrow".
    private static func toggled(
        _ id: UUID,
        in selection: Set<UUID>?,
        all: [StatisticsViewModel.FilterOption]
    ) -> Set<UUID>? {
        var current = selection ?? Set(all.map(\.id))
        if current.contains(id) {
            current.remove(id)
        } else {
            current.insert(id)
        }
        return current.count == all.count ? nil : current
    }

    private func row(
        option: StatisticsViewModel.FilterOption,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        rowBody(isSelected: isSelected, action: action) {
            HStack(spacing: 12) {
                CategoryAvatar(
                    imageData: option.imageData,
                    icon: option.icon,
                    colorHex: option.colorHex,
                    size: 30
                )
                Text(option.name)
                    .font(DS.Font.system(size: 17))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
            }
        }
    }

    private func row(
        title: String, isSelected: Bool, action: @escaping () -> Void
    ) -> some View {
        rowBody(isSelected: isSelected, action: action) {
            Text(title)
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textPrimary)
        }
    }

    private func rowBody<Label: View>(
        isSelected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button {
            HapticsEngine.shared.keyTap()
            action()
        } label: {
            HStack {
                label()
                Spacer(minLength: 8)
                ZStack {
                    if isSelected {
                        Circle().fill(DS.Colors.badge)
                        Image(systemName: "checkmark")
                            .font(DS.Font.system(size: 14, weight: .bold))
                            .foregroundStyle(DS.Colors.onBadge)
                    } else {
                        Circle().strokeBorder(DS.Colors.separator, lineWidth: 1.5)
                    }
                }
                .frame(width: 30, height: 30)
            }
            .padding(.horizontal, 20)
            .frame(height: 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var separator: some View {
        DS.Colors.separator
            .frame(height: 1)
            .padding(.horizontal, 20)
    }
}

/// Solid surfaces for this sheet — deliberately not the glass `dsSurfaceCard`.
private extension View {
    func solidCard() -> some View {
        background(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).fill(DS.Colors.card))
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(DS.Colors.separator.opacity(0.5), lineWidth: 1)
            )
    }
}
