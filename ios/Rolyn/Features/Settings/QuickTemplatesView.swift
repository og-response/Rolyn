import Observation
import SwiftUI

@MainActor
@Observable
final class QuickTemplatesViewModel {
    private(set) var templates: [QuickTemplate] = []
    private(set) var accounts: [Account] = []
    private(set) var categories: [Category] = []
    private(set) var isLoaded = false
    var errorMessage: String?

    private var workspaceId = Workspace.defaultId
    private let deps: AppDependencies
    private let settings: AppSettings

    init(deps: AppDependencies, settings injectedSettings: AppSettings? = nil) {
        self.deps = deps
        settings = injectedSettings ?? .shared
    }

    var canAdd: Bool { isLoaded && !accounts.isEmpty && templates.count < QuickTemplate.limit }

    func load() async {
        do {
            try await deps.bootstrap()
            let scope = try await deps.activeScope(settings: settings)
            workspaceId = scope.workspace.id
            accounts = scope.accounts
            categories = try await deps.categories.all(workspaceId: workspaceId)
            templates = try await deps.quickTemplates.quickTemplates(workspaceId: workspaceId)
            isLoaded = true
        } catch {
            errorMessage = "Couldn't load quick expenses"
        }
    }

    func draft() -> QuickTemplate? {
        guard let account = accounts.first(where: \.isMain) ?? accounts.first else { return nil }
        return QuickTemplate(
            id: UUID(), workspaceId: workspaceId, name: "", money: Money(amountMinor: 0, currency: account.currency),
            accountId: account.id, categoryId: Category.uncategorizedId, createdAt: deps.clock.now
        )
    }

    func save(_ template: QuickTemplate) async {
        guard templates.contains(where: { $0.id == template.id }) || canAdd else { return }
        await change("Couldn't save this quick expense") { try await deps.quickTemplates.saveQuickTemplate(template) }
    }

    @discardableResult
    func delete(_ template: QuickTemplate) async -> Bool {
        await change("Couldn't delete this quick expense") {
            try await deps.quickTemplates.deleteQuickTemplate(id: template.id, workspaceId: template.workspaceId)
        }
    }

    func category(_ template: QuickTemplate) -> Category? {
        categories.first { $0.id == template.effectiveCategoryId } ?? categories.first { $0.id == template.categoryId }
    }

    func title(_ template: QuickTemplate) -> String {
        template.name.isEmpty ? category(template)?.name ?? "Expense" : template.name
    }

    func subtitle(_ template: QuickTemplate) -> String {
        [category(template)?.name, accounts.first { $0.id == template.accountId }?.name].compactMap(\.self).joined(separator: " · ")
    }

    @discardableResult
    private func change(_ failure: String, _ body: () async throws -> Void) async -> Bool {
        do {
            try await body()
            deps.noteDataChanged()
            await load()
            return true
        } catch {
            errorMessage = failure
            return false
        }
    }
}

struct QuickTemplatesView: View {
    @State private var viewModel: QuickTemplatesViewModel
    @State private var editing: QuickTemplate?
    @State private var openRow: UUID?
    private let deps: AppDependencies

    init(deps: AppDependencies) {
        self.deps = deps
        _viewModel = State(initialValue: QuickTemplatesViewModel(deps: deps))
    }

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Save up to \(QuickTemplate.limit) expenses you repeat, then log one with a tap from the Quick Expenses widget.")
                        .font(DS.Font.system(size: 14))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 6)
                    if !viewModel.templates.isEmpty { list }
                    if viewModel.canAdd {
                        Button("Add quick expense") {
                            HapticsEngine.shared.keyTap()
                            editing = viewModel.draft()
                        }
                        .buttonStyle(.dsPrimary)
                        .accessibilityIdentifier("templates.add")
                    }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 32)
                .animation(DS.Motion.spring, value: viewModel.templates)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Quick expenses")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { template in
            QuickTemplateFormView(
                template: template,
                isNew: !viewModel.templates.contains { $0.id == template.id },
                accounts: viewModel.accounts,
                categories: viewModel.categories
            ) { saved in Task { await viewModel.save(saved) } }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .task(id: deps.dataRevision) { await viewModel.load() }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(viewModel.templates) { template in
                if template.id != viewModel.templates.first?.id { RowSeparator(leadingInset: 66) }
                SwipeToDeleteRow(rowID: template.id, openRow: $openRow) {
                    await viewModel.delete(template)
                } content: {
                    Button {
                        HapticsEngine.shared.keyTap()
                        editing = template
                    } label: { row(template) }
                    .buttonStyle(.dsRow)
                    .accessibilityAction(named: "Delete") { Task { await viewModel.delete(template) } }
                }
            }
        }
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
    }

    private func row(_ template: QuickTemplate) -> some View {
        let category = viewModel.category(template)
        return HStack(spacing: 12) {
            CategoryAvatar(
                imageData: category?.imageData, icon: category?.icon ?? "questionmark",
                colorHex: category?.colorHex ?? 0x8E8E93, size: 38, cornerRadius: nil
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.title(template))
                    .font(DS.Font.system(size: 16.5, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
                Text(viewModel.subtitle(template))
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Formatters.money(minor: template.money.amountMinor, currency: template.money.currency))
                .font(DS.Font.system(size: 16.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textPrimary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 62)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct QuickTemplateFormView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: QuickTemplate
    @State private var amount: String
    @State private var picksCategory = false
    private let isNew: Bool
    private let accounts: [Account]
    private let categories: [Category]
    private let onSave: (QuickTemplate) -> Void

    init(
        template: QuickTemplate, isNew: Bool, accounts: [Account], categories: [Category],
        onSave: @escaping (QuickTemplate) -> Void
    ) {
        _draft = State(initialValue: template)
        _amount = State(initialValue: template.money.amountMinor > 0
            ? CalculatorEngine(magnitudeOf: template.money)
                .displayText(decimal: CalculatorEngine.decimalSeparator(for: template.money.currency))
            : "")
        self.isNew = isNew
        self.accounts = accounts
        self.categories = categories
        self.onSave = onSave
    }

    private var account: Account? { accounts.first { $0.id == draft.accountId } }
    private var category: Category? {
        categories.first { $0.id == draft.effectiveCategoryId } ?? categories.first { $0.id == draft.categoryId }
    }

    private var result: QuickTemplate? {
        guard let account, let money = ReceiptParser.parseAmount(amount, currency: account.currency), money.amountMinor > 0
        else { return nil }
        var template = draft
        template.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        template.money = money
        return template
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(spacing: 0) {
                        amountRow
                        RowSeparator(leadingInset: 16)
                        TextField("", text: $draft.name, prompt: Text("Name, like Coffee").foregroundStyle(DS.Colors.textTertiary))
                            .font(DS.Font.system(size: 17))
                            .foregroundStyle(DS.Colors.textPrimary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 56)
                            .accessibilityIdentifier("template.name")
                        RowSeparator(leadingInset: 16)
                        Button { picksCategory = true } label: {
                            choice("Category", value: category?.name ?? "Choose", symbol: "chevron.right")
                        }
                        .buttonStyle(.dsRow)
                        .accessibilityIdentifier("template.category")
                        if accounts.count > 1 {
                            RowSeparator(leadingInset: 16)
                            Menu {
                                ForEach(accounts) { account in
                                    Button(account.name) { draft.accountId = account.id }
                                }
                            } label: {
                                choice("Account", value: account?.name ?? "Choose", symbol: "chevron.up.chevron.down")
                            }
                        }
                    }
                    .dsSurfaceCard(cornerRadius: DS.Radius.card)
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 16)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.immediately)
            }
            .navigationTitle(isNew ? "New quick expense" : "Edit quick expense")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let result else { return }
                        HapticsEngine.shared.saved()
                        onSave(result)
                        dismiss()
                    }
                    .disabled(result == nil)
                    .accessibilityIdentifier("template.save")
                }
            }
            .sheet(isPresented: $picksCategory) {
                CategoryPickerSheet(
                    categories: categories, kind: .expense,
                    selectedCategoryId: draft.categoryId, selectedSubcategoryId: draft.subcategoryId,
                    merchantName: nil, alwaysUseForMerchant: .constant(false)
                ) { categoryId, subcategoryId in
                    draft.categoryId = categoryId
                    draft.subcategoryId = subcategoryId
                    picksCategory = false
                }
            }
        }
    }

    private var amountRow: some View {
        HStack(spacing: 8) {
            Text("Amount")
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textSecondary)
            TextField("", text: $amount, prompt: Text("0").foregroundStyle(DS.Colors.textTertiary))
                .font(DS.Font.system(size: 17))
                .monospacedDigit()
                .foregroundStyle(DS.Colors.textPrimary)
                .multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad)
                .accessibilityLabel("Amount")
                .accessibilityIdentifier("template.amount")
            Text(account.map { CurrencyCatalog.symbol(for: $0.currency) } ?? "")
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textTertiary)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
    }

    private func choice(_ title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(DS.Colors.textSecondary)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(DS.Colors.textPrimary).lineLimit(1)
            Image(systemName: symbol)
                .font(DS.Font.system(size: 12, weight: .semibold))
                .foregroundStyle(DS.Colors.textTertiary)
        }
        .font(DS.Font.system(size: 17))
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}
