import SwiftUI

/// Confirmation list for a voice memo that held several purchases. Each parsed
/// item becomes a draft transaction; "Save all" commits them in one batch.
struct VoiceMultiConfirmView: View {
    @State private var viewModel: VoiceMultiConfirmViewModel
    @State private var isSaving = false
    @Environment(\.dismiss) private var dismiss

    private let onDone: () async -> Void

    init(
        deps: AppDependencies,
        items: [ParsedVoiceTransaction],
        onDone: @escaping () async -> Void
    ) {
        _viewModel = State(initialValue: VoiceMultiConfirmViewModel(deps: deps, items: items))
        self.onDone = onDone
    }

    var body: some View {
        ZStack {
            DS.Colors.background.ignoresSafeArea()
            VStack(spacing: 0) {
                navBar
                if !viewModel.isReady {
                    Spacer()
                    ProgressView().controlSize(.large).tint(DS.Colors.accent)
                    Spacer()
                } else if viewModel.rows.isEmpty {
                    Spacer()
                    Text("Couldn't prepare these entries.")
                        .font(DS.Font.system(size: 15, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                    Spacer()
                } else {
                    list
                    saveBar
                }
            }
        }
        .task { await viewModel.load() }
    }

    private var title: String {
        let count = viewModel.rows.count
        if count == 0 { return "Voice entry" }
        return count == 1 ? "1 entry" : "\(count) entries"
    }

    private var navBar: some View {
        HStack {
            CircleIconButton(systemName: "xmark", tint: DS.Colors.textPrimary) { dismiss() }
                .accessibilityLabel("Close")
            Spacer()
            Text(title)
                .font(DS.Font.system(size: 17, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer()
            Color.clear.frame(width: 40, height: 40)
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private var list: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(viewModel.rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Divider().overlay(DS.Colors.hairline).padding(.leading, 64)
                    }
                    rowView(row)
                }
            }
            .background(DS.Colors.card, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(DS.Colors.hairline, lineWidth: 1)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    private func rowView(_ row: VoiceMultiConfirmViewModel.Row) -> some View {
        HStack(spacing: 12) {
            CategoryAvatar(
                imageData: row.imageData,
                icon: row.icon,
                colorHex: row.colorHex,
                size: 40
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                if let categoryName = row.categoryName {
                    Text(categoryName)
                        .font(DS.Font.system(size: 13))
                        .foregroundStyle(DS.Colors.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Text(row.amountText)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 60)
    }

    private var saveBar: some View {
        Button {
            isSaving = true
            Task {
                let ok = await viewModel.saveAll()
                isSaving = false
                if ok {
                    await onDone()
                    dismiss()
                }
            }
        } label: {
            ZStack {
                Text("Save all · \(viewModel.totalText)").opacity(isSaving ? 0 : 1)
                if isSaving { ProgressView().tint(DS.Colors.onForest) }
            }
        }
        .buttonStyle(.dsPrimary)
        .allowsHitTesting(!isSaving)
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.bottom, 12)
    }
}

@MainActor
@Observable
final class VoiceMultiConfirmViewModel {
    struct Row: Identifiable {
        let id = UUID()
        let title: String
        let categoryName: String?
        let icon: String
        let colorHex: UInt32
        var imageData: Data?
        let logoQuery: String?
        let amountText: String
        let transaction: Transaction
    }

    private(set) var rows: [Row] = []
    private(set) var isReady = false
    private(set) var totalText = ""

    private let deps: AppDependencies
    private let settings: AppSettings
    private let items: [ParsedVoiceTransaction]

    init(deps: AppDependencies, items: [ParsedVoiceTransaction], settings: AppSettings = .shared) {
        self.deps = deps
        self.items = items
        self.settings = settings
    }

    func load() async {
        guard let data = try? await deps.transactionEntryData(settings: settings),
              let account = anchorAccount(in: data.accounts) else {
            isReady = true
            return
        }

        rows = items.compactMap { build($0, account: account, categories: data.categories) }
        let totalMinor = rows.reduce(0) { $0 + $1.transaction.money.magnitudeMinor }
        totalText = Formatters.money(minor: totalMinor, currency: account.currency)
        isReady = true
        await resolveBrandLogos()
    }

    /// Merchant logos (Apple, Starbucks, …) pop in over the category icon, so a
    /// known brand shows its own mark — matching every other transaction row.
    private func resolveBrandLogos() async {
        let queries = Set(rows.compactMap { row -> String? in
            row.imageData == nil ? row.logoQuery : nil
        })
        guard !queries.isEmpty else { return }

        let provider = deps.logoProvider(settings: settings)
        let logos = await withTaskGroup(of: (String, Data?).self, returning: [String: Data].self) { group in
            for query in queries {
                group.addTask { (query, await provider.logo(forBrand: query)) }
            }
            var result: [String: Data] = [:]
            for await (query, data) in group {
                if let data { result[query] = data }
            }
            return result
        }

        for index in rows.indices where rows[index].imageData == nil {
            if let query = rows[index].logoQuery, let data = logos[query] {
                rows[index].imageData = data
            }
        }
    }

    func saveAll() async -> Bool {
        guard !rows.isEmpty else { return false }
        do {
            try await deps.edits.save(rows.map(\.transaction))
            HapticsEngine.shared.saved()
            return true
        } catch {
            return false
        }
    }

    private func anchorAccount(in accounts: [Account]) -> Account? {
        accounts.first { $0.id == settings.selectedAccountId }
            ?? accounts.first(where: \.isMain)
            ?? accounts.first
    }

    private func build(_ item: ParsedVoiceTransaction, account: Account, categories: [Category]) -> Row? {
        guard let money = Money(validating: item.amount, currency: account.currency),
              money.amountMinor > 0 else { return nil }

        let matched = matchCategory(item.categoryName, in: categories)
        let merchant = item.merchant?.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = item.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let comment = merchant.flatMap { $0.isEmpty ? nil : $0 } ?? note
        let title = comment.isEmpty ? (matched?.name ?? "Expense") : comment

        let transaction = Transaction(
            id: UUID(),
            money: money,
            kind: item.kind == .income ? .income : .expense,
            date: item.date,
            accountId: account.id,
            categoryId: matched?.parentId ?? matched?.id,
            subcategoryId: matched?.parentId == nil ? nil : matched?.id,
            merchantId: nil,
            originalMerchantName: (merchant?.isEmpty == false) ? merchant : nil,
            categorizationSource: .automatic,
            categorizationConfidence: .medium,
            comment: comment,
            needsReview: true,
            recurringRuleId: nil,
            importKey: nil
        )
        return Row(
            title: title,
            categoryName: matched?.name,
            icon: matched?.icon ?? "tag.fill",
            colorHex: matched?.colorHex ?? 0x8E8E93,
            imageData: matched?.imageData,
            logoQuery: BrandDomainGuesser.logoQuery(for: merchant)
                ?? BrandDomainGuesser.logoQuery(for: comment),
            amountText: Formatters.money(minor: money.amountMinor, currency: account.currency),
            transaction: transaction
        )
    }

    private func matchCategory(_ name: String?, in categories: [Category]) -> Category? {
        guard let needle = name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !needle.isEmpty else { return nil }
        let matches = categories.filter { !$0.isSystem && $0.name.lowercased() == needle }
        return matches.first { $0.parentId != nil } ?? matches.first
    }
}
