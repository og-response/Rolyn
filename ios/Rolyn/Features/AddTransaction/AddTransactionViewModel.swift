import Foundation
import Observation
import os

@MainActor
@Observable
final class AddTransactionViewModel {

    enum EntryKind: Hashable {
        case expense, income, transfer
    }

    enum Recurrence: Hashable {
        case none, monthly, yearly
    }

    var engine = CalculatorEngine()
    private(set) var typedReceived: CalculatorEngine?
    var isEditingReceived = false
    var kind: EntryKind = .expense {
        didSet {
            guard kind != oldValue else { return }
            clearReceived()
            rebuildCategoryIndex()
            normalizeSelectedCategory()
            normalizeDestinationAccount()
        }
    }
    var date: Date
    var comment = ""
    var recurrence: Recurrence = .none
    var showDatePicker = false
    var showCategoryForm = false
    var showCategorySearch = false
    var categoryBeingEdited: Category?
    private(set) var categoryDraftParentId: UUID?
    var alwaysUseForMerchant = false
    private var hadMerchantRule = false

    var keepOpenAfterSave = false
    private(set) var savedCount = 0
    private var scannedNeedsReview = false

    private(set) var accounts: [Account] = []
    private(set) var categories: [Category] = [] {
        didSet { rebuildCategoryIndex() }
    }
    private(set) var merchants: [UUID: Merchant] = [:]
    var selectedAccountId: UUID? {
        didSet {
            guard selectedAccountId != oldValue else { return }
            clearReceived()
            normalizeDestinationAccount()
        }
    }
    var selectedDestinationAccountId: UUID? {
        didSet {
            guard selectedDestinationAccountId != oldValue else { return }
            clearReceived()
        }
    }
    var selectedCategoryId: UUID = Category.uncategorizedId
    private(set) var expandedRootCategoryId: UUID?

    private(set) var editingTransaction: Transaction?
    var isEditing: Bool { editingTransaction != nil }

    private let deps: AppDependencies
    private let settings: AppSettings

    init(
        deps: AppDependencies,
        editing: Transaction? = nil,
        settings injectedSettings: AppSettings? = nil
    ) {
        let settings = injectedSettings ?? .shared
        self.deps = deps
        self.settings = settings
        self.editingTransaction = editing
        self.date = editing?.date ?? deps.clock.now

        if let editing {
            kind = {
                switch editing.kind {
                case .income: .income
                case .expense, .adjustment: .expense
                case .transfer: .transfer
                }
            }()
            comment = editing.displayTitle() ?? editing.comment
            selectedAccountId = editing.accountId
            if case .transfer(let destinationId) = editing.kind {
                selectedDestinationAccountId = destinationId
            }
            selectedCategoryId = editing.subcategoryId ?? editing.categoryId ?? Category.uncategorizedId
            engine = Self.engine(for: editing.money)
            typedReceived = editing.received.map(Self.engine)
        }

        if let cached = deps.cachedTransactionEntryData(workspaceId: settings.selectedWorkspaceId) {
            show(cached)
        }
    }

    private static func engine(for money: Money) -> CalculatorEngine {
        CalculatorEngine(magnitudeOf: money)
    }

    var selectedAccount: Account? {
        accounts.first { $0.id == selectedAccountId } ?? accounts.first
    }

    var selectedDestinationAccount: Account? {
        accounts.first { $0.id == selectedDestinationAccountId }
    }

    var destinationAccounts: [Account] {
        guard let source = selectedAccount else { return [] }
        return accounts.filter { $0.id != source.id }
    }

    var transferUnavailableMessage: String? {
        guard kind == .transfer else { return nil }
        guard accounts.count > 1 else { return "Add another account to make a transfer" }
        return nil
    }

    var isCrossCurrency: Bool {
        guard kind == .transfer, let source = selectedAccount, let destination = selectedDestinationAccount
        else { return false }
        return destination.currency != source.currency
    }

    private static let largestTypedAmount = Decimal(string: "999999999.99")!

    private var sentMoney: Money? {
        selectedAccount.flatMap { Money(validating: engine.committedValue, currency: $0.currency) }
    }

    private var suggestedReceived: Money? {
        guard isCrossCurrency, let sent = sentMoney, let target = selectedDestinationAccount?.currency,
              let money = deps.exchangeRates.convert(sent, to: target, on: date),
              money.decimalValue <= Self.largestTypedAmount else { return nil }
        return money
    }

    private var receivedMoney: Money? {
        guard isCrossCurrency, let target = selectedDestinationAccount?.currency else { return nil }
        guard let typedReceived else { return suggestedReceived }
        return Money(validating: typedReceived.committedValue, currency: target)
    }

    private var receivedEngine: CalculatorEngine {
        typedReceived ?? suggestedReceived.map(Self.engine) ?? CalculatorEngine()
    }

    func editAmount(_ edit: (inout CalculatorEngine) -> Void, continuing: Bool = false) {
        guard isCrossCurrency, isEditingReceived else {
            edit(&engine)
            return
        }
        var received = typedReceived ?? (continuing ? receivedEngine : CalculatorEngine())
        edit(&received)
        typedReceived = received
    }

    func clearReceived() {
        typedReceived = nil
        isEditingReceived = false
    }

    func useOfficialRate() {
        typedReceived = nil
    }

    var canUseOfficialRate: Bool { typedReceived != nil && suggestedReceived != nil }

    var transferRateText: String? {
        guard isCrossCurrency, let source = selectedAccount?.currency,
              let target = selectedDestinationAccount?.currency else { return nil }
        if typedReceived != nil {
            guard let sent = sentMoney, let received = receivedMoney,
                  sent.amountMinor > 0, received.amountMinor > 0 else { return "Enter the received amount" }
            return Self.rateLine(received.decimalValue / sent.decimalValue, from: source, to: target) + " · your rate"
        }
        guard let rate = deps.exchangeRates.rate(from: source, to: target, on: date) else {
            return "No rate for this date. Enter the received amount."
        }
        return Self.rateLine(rate, from: source, to: target)
    }

    private static func rateLine(_ rate: Decimal, from source: Currency, to target: Currency) -> String {
        let style = Decimal.FormatStyle(locale: Locale(identifier: "en_US")).precision(.fractionLength(2...4))
        return rate >= 1
            ? "1 \(source.code) = \(rate.formatted(style)) \(target.code)"
            : "1 \(target.code) = \((1 / rate).formatted(style)) \(source.code)"
    }

    var selectedCategory: Category? {
        categoryById[selectedCategoryId]
    }

    var selectedRootCategory: Category? {
        guard let selectedCategory else { return nil }
        return selectedCategory.parentId.flatMap { categoryById[$0] } ?? selectedCategory
    }

    var selectedCategoryPath: String {
        guard let selectedCategory else { return "" }
        guard let root = selectedRootCategory, root.id != selectedCategory.id else {
            return selectedCategory.name
        }
        return "\(root.name) · \(selectedCategory.name)"
    }

    var merchantName: String? {
        if let merchantId = editingTransaction?.merchantId ?? scannedMerchantId {
            return merchants[merchantId]?.canonicalName
                ?? editingTransaction?.originalMerchantName
                ?? scannedOriginalMerchantName
        }
        return editingTransaction?.originalMerchantName ?? scannedOriginalMerchantName
    }

    private(set) var merchantLogoData: Data?
    private var scannedMerchantId: UUID?
    private var scannedOriginalMerchantName: String?

    private(set) var categoriesForCurrentKind: [Category] = []

    private(set) var visibleCategories: [Category] = []

    private var categoryById: [UUID: Category] = [:]
    private var subcategoriesByRoot: [UUID: [Category]] = [:]

    func subcategories(of rootId: UUID) -> [Category] {
        subcategoriesByRoot[rootId] ?? []
    }

    private func rebuildCategoryIndex() {
        categoryById = Dictionary(
            categories.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        let required = requiredCategoryKind
        let usable = categories.filter { category in
            category.isSystem || category.kind == .both || category.kind == required
        }
        categoriesForCurrentKind = usable

        var roots: [Category] = []
        var children: [UUID: [Category]] = [:]
        for category in usable {
            if let parentId = category.parentId {
                children[parentId, default: []].append(category)
            } else {
                roots.append(category)
            }
        }
        visibleCategories = roots.sorted { lhs, rhs in
            if lhs.isSystem != rhs.isSystem { return lhs.isSystem }
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        subcategoriesByRoot = children.mapValues { group in
            group.sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
    }

    var categoryLightHex: UInt32? {
        guard kind != .transfer, let selectedCategory, !selectedCategory.isSystem else { return nil }
        return selectedCategory.colorHex
    }

    func beginCreatingCategory(under parentId: UUID?) {
        categoryDraftParentId = parentId
        showCategoryForm = true
    }

    func finishCreatingCategory() {
        categoryDraftParentId = nil
        showCategoryForm = false
    }

    func selectRootCategory(_ category: Category) {
        guard category.parentId == nil else { return }
        selectedCategoryId = category.id
        expandedRootCategoryId = subcategories(of: category.id).isEmpty ? nil : category.id
    }

    func focusRootCategory(_ category: Category) {
        guard category.parentId == nil else { return }
        selectedCategoryId = category.id
        expandedRootCategoryId = nil
    }

    func selectSubcategory(_ category: Category, under root: Category) {
        guard category.parentId == root.id else { return }
        selectedCategoryId = category.id
        expandedRootCategoryId = root.id
    }

    func selectRootWithinSubcategoryContext(_ root: Category) {
        guard root.parentId == nil, !subcategories(of: root.id).isEmpty else { return }
        selectedCategoryId = root.id
        expandedRootCategoryId = root.id
    }

    func leaveSubcategoryContext() {
        guard let root = categoryContextRoot else { return }
        selectedCategoryId = root.id
        expandedRootCategoryId = nil
    }

    var selectedSubcategory: Category? {
        guard selectedCategory?.parentId != nil else { return nil }
        return selectedCategory
    }

    var isShowingSubcategoryContext: Bool {
        guard let root = categoryContextRoot else { return false }
        return !(subcategoriesByRoot[root.id] ?? []).isEmpty
    }

    var categoryContextRoot: Category? {
        let rootId = expandedRootCategoryId ?? selectedCategory?.parentId
        guard let rootId, let root = categoryById[rootId], root.parentId == nil else { return nil }
        return root
    }

    var selectedRootSubcategories: [Category] {
        guard let rootId = categoryContextRoot?.id else { return [] }
        return subcategories(of: rootId)
    }

    var categoryDraftParent: Category? {
        guard let categoryDraftParentId else { return nil }
        return categories.first { $0.id == categoryDraftParentId }
    }

    var categoryDraftKind: CategoryKind {
        categoryDraftParent?.kind ?? requiredCategoryKind
    }

    func makeCategoryDraft(parentId: UUID? = nil) -> Category {
        let parent = parentId.flatMap { id in categories.first { $0.id == id } }
        let draftKind = parent?.kind ?? (kind == .income ? .income : .expense)
        return Category(
            id: UUID(),
            workspaceId: selectedAccount?.workspaceId ?? accounts.first?.workspaceId,
            name: "",
            icon: CatalogPresets.categoryIcons.first ?? "tag.fill",
            colorHex: CatalogPresets.colors.first ?? 0xFFC432,
            parentId: parent?.id, isSystem: false,
            kind: draftKind
        )
    }

    private var existingCategoryNames: Set<String> {
        Set(categories.map { $0.name.lowercased() })
    }

    var categoryTemplatesForDraft: [CatalogPresets.CategoryTemplate] {
        CatalogPresets.suggestedCategoryTemplates(for: categoryDraftKind).filter {
            !existingCategoryNames.contains($0.name.lowercased())
        }
    }

    private static let log = Logger(subsystem: "com.ostinos.rolyn", category: "AddTransaction")

    func createCategory(_ category: Category) async throws {
        try await persistCategory(category)
        selectedCategoryId = category.id
        expandedRootCategoryId = category.parentId
    }

    func updateCategory(_ category: Category) async throws {
        try await persistCategory(category)
    }

    func beginEditingCategory(_ category: Category) {
        guard !category.isSystem else { return }
        categoryBeingEdited = category
    }

    func parentOptions(forEditing category: Category) -> [Category] {
        guard subcategories(of: category.id).isEmpty else { return [] }
        return categoriesForCurrentKind.filter {
            !$0.isSystem && $0.parentId == nil && $0.id != category.id
        }
    }

    func deleteCategory(_ category: Category) async throws {
        guard !category.isSystem else { return }
        let workspaceId = category.workspaceId
        categoryBeingEdited = nil
        if selectedCategoryId == category.id { selectedCategoryId = Category.uncategorizedId }
        try await deps.categories.deleteCategory(id: category.id)
        categories = try await deps.categories.all(workspaceId: workspaceId)
        deps.primeTransactionEntryData(
            workspaceId: workspaceId ?? selectedAccount?.workspaceId ?? Workspace.defaultId,
            accounts: accounts,
            categories: categories
        )
    }

    private func persistCategory(_ category: Category) async throws {
        try await deps.categories.save(category)
        categories = try await deps.categories.all(workspaceId: category.workspaceId)
        deps.primeTransactionEntryData(
            workspaceId: category.workspaceId
                ?? selectedAccount?.workspaceId
                ?? Workspace.defaultId,
            accounts: accounts,
            categories: categories
        )
    }

    func nest(childId: String, under parent: Category) async {
        guard let uuid = UUID(uuidString: childId),
              let child = categoryById[uuid],
              child.id != parent.id,
              !child.isSystem, !parent.isSystem,
              child.parentId == nil, parent.parentId == nil,
              subcategories(of: child.id).isEmpty,
              parent.kind == .both || child.kind == .both || parent.kind == child.kind
        else { return }
        var moved = child
        moved.parentId = parent.id
        moved.sortOrder = (subcategories(of: parent.id).map(\.sortOrder).max() ?? -1) + 1
        await saveMoved([moved], expand: parent.id)
    }

    func makeTopLevel(childId: String) async {
        guard let uuid = UUID(uuidString: childId),
              let child = categoryById[uuid], child.parentId != nil
        else { return }
        var moved = child
        moved.parentId = nil
        moved.sortOrder = (visibleCategories.filter { !$0.isSystem }.map(\.sortOrder).max() ?? -1) + 1
        await saveMoved([moved], expand: nil)
    }

    func reorderChild(_ draggedId: String, onto target: Category) async {
        guard let uuid = UUID(uuidString: draggedId),
              let dragged = categoryById[uuid],
              dragged.id != target.id,
              let parentId = dragged.parentId,
              target.parentId == parentId
        else { return }
        var ordered = subcategories(of: parentId).map(\.id)
        ordered.removeAll { $0 == dragged.id }
        guard let targetIndex = ordered.firstIndex(of: target.id) else { return }
        ordered.insert(dragged.id, at: targetIndex)
        var updated: [Category] = []
        for (index, id) in ordered.enumerated() {
            guard var category = categoryById[id], category.sortOrder != index else { continue }
            category.sortOrder = index
            updated.append(category)
        }
        await saveMoved(updated, expand: parentId)
    }

    private func saveMoved(_ moved: [Category], expand: UUID?) async {
        guard !moved.isEmpty else { return }
        do {
            for category in moved { try await deps.categories.save(category) }
            let workspaceId = moved.first?.workspaceId
            categories = try await deps.categories.all(workspaceId: workspaceId)
            deps.primeTransactionEntryData(
                workspaceId: workspaceId ?? selectedAccount?.workspaceId ?? Workspace.defaultId,
                accounts: accounts,
                categories: categories
            )
            expandedRootCategoryId = expand
        } catch {
            categories = (try? await deps.categories.all(workspaceId: moved.first?.workspaceId)) ?? categories
        }
    }

    private var editsReceived: Bool { isCrossCurrency && isEditingReceived }
    private var shownEngine: CalculatorEngine { editsReceived ? receivedEngine : engine }
    private var shownCurrency: Currency {
        editsReceived ? selectedDestinationAccount?.currency ?? entryCurrency : entryCurrency
    }
    private var shownDecimal: String { CalculatorEngine.decimalSeparator(for: shownCurrency) }

    var amountText: String {
        let engine = shownEngine
        if engine.hasPendingOperation,
           let result = Money(validating: engine.committedValue, currency: shownCurrency) {
            return Formatters.money(minor: result.amountMinor, currency: shownCurrency)
        }
        let digits = engine.displayText(decimal: shownDecimal)
        let symbol = CurrencyCatalog.symbol(for: shownCurrency)
        return Formatters.symbolLeads(shownCurrency) ? "\(symbol)\(digits)" : "\(digits)\u{00A0}\(symbol)"
    }
    var amountValue: Double { NSDecimalNumber(decimal: shownEngine.committedValue).doubleValue }
    var expressionText: String? { shownEngine.expressionText(decimal: shownDecimal) }
    var savingText: String? {
        guard canSave, let money = sentMoney else { return nil }
        return Formatters.money(minor: money.amountMinor, currency: money.currency)
    }
    var decimalSeparator: String { shownDecimal }
    private var entryCurrency: Currency { selectedAccount?.currency ?? AppSettings.shared.mainCurrency }
    var dateText: String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: deps.clock.now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: deps.clock.now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        return Formatters.shortDate(date)
    }
    var canSave: Bool {
        guard let source = selectedAccount,
              let money = Money(validating: engine.committedValue, currency: source.currency),
              money.amountMinor > 0 else { return false }
        guard kind == .transfer else { return true }
        guard let destination = selectedDestinationAccount, destination.id != source.id else { return false }
        return !isCrossCurrency || (receivedMoney?.amountMinor ?? 0) > 0
    }

    func transferAmountText(isSource: Bool) -> String {
        guard let money = isSource ? sentMoney : receivedMoney else { return "—" }
        return Formatters.money(minor: money.magnitudeMinor, currency: money.currency)
    }

    func load() async {
        do {
            show(try await deps.transactionEntryData())
            Task { [deps, accounts] in await deps.refreshExchangeRates(for: accounts) }
            await loadMerchantContext()
        } catch {
            Self.log.error("add-transaction load failed: \(String(describing: error))")
        }
    }

    private func show(_ entryData: AppDependencies.TransactionEntryData) {
        if accounts != entryData.accounts { accounts = entryData.accounts }
        if categories != entryData.categories {
            categories = entryData.categories
            normalizeSelectedCategory()
            expandedRootCategoryId = selectedCategory?.parentId
        }
        if selectedAccountId == nil {
            let focusedId = settings.homeShowsAllAccounts ? nil : settings.selectedAccountId
            selectedAccountId = focusedId.flatMap { savedId in
                accounts.contains(where: { $0.id == savedId }) ? savedId : nil
            } ?? accounts.first(where: \.isMain)?.id ?? accounts.first?.id
        }
        normalizeDestinationAccount()
    }

    private func loadMerchantContext() async {
        guard deps.isStoreReady else { return }
        let store = deps.merchants
        do {
            merchants = Dictionary(first: try await store.allMerchants())
            if let merchantId = editingTransaction?.merchantId {
                hadMerchantRule = try await store.allMerchantCategoryRules(workspaceId: selectedAccount?.workspaceId)
                    .contains { $0.merchantId == merchantId }
                alwaysUseForMerchant = hadMerchantRule
            }
        } catch {
            Self.log.error("merchant context load failed: \(String(describing: error))")
        }
    }

    func prepareForNextEntry() {
        engine = CalculatorEngine()
        clearReceived()
        comment = ""
        savedCount += 1
        scannedNeedsReview = false
        scannedMerchantId = nil
        scannedOriginalMerchantName = nil
        merchantLogoData = nil
    }

    func applyScan(_ receipt: ScannedReceipt) async {
        kind = .expense
        if let total = receipt.total, total.amountMinor > 0 {
            engine = Self.engine(for: total)
        }
        if let purchasedAt = receipt.purchasedAt {
            date = purchasedAt
        }
        let merchant = receipt.merchant?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let merchant, !merchant.isEmpty,
           comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            comment = merchant
        }
        scannedNeedsReview = true
        scannedOriginalMerchantName = (merchant?.isEmpty == false) ? merchant : nil
        scannedMerchantId = nil
        if let merchant, !merchant.isEmpty {
            await guessCategory(for: merchant)
            await refreshMerchantLogo()
        } else {
            merchantLogoData = nil
        }
    }

    func beginScanReview(_ receipt: ScannedReceipt) async {
        engine = CalculatorEngine()
        comment = ""
        selectedCategoryId = Category.uncategorizedId
        await applyScan(receipt)
    }

    func finishScanReview(_ receipt: ScannedReceipt) -> Transaction? {
        kind = .expense
        engine = receipt.total.map { Self.engine(for: $0) } ?? CalculatorEngine()
        if let purchasedAt = receipt.purchasedAt { date = purchasedAt }
        let name = receipt.merchant?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        comment = name
        if name != scannedOriginalMerchantName ?? "" {
            scannedOriginalMerchantName = name.isEmpty ? nil : name
            scannedMerchantId = nil
        }
        guard receipt.currency == selectedAccount?.currency else { return nil }
        return makeTransaction()
    }

    func applyVoice(_ parsed: ParsedVoiceTransaction) async {
        kind = parsed.kind == .income ? .income : .expense
        if let account = selectedAccount,
           let money = Money(validating: parsed.amount, currency: account.currency),
           money.amountMinor > 0 {
            engine = Self.engine(for: money)
        }
        date = parsed.date

        let merchant = parsed.merchant?.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = parsed.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let commentText = (merchant?.isEmpty == false ? merchant : nil) ?? (note.isEmpty ? nil : note)
        if let commentText,
           comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            comment = commentText
        }

        scannedNeedsReview = true
        scannedOriginalMerchantName = (merchant?.isEmpty == false) ? merchant : nil
        scannedMerchantId = nil

        let matchedCategory = parsed.categoryName.map { selectCategoryByName($0) } ?? false
        if !matchedCategory, let merchant, !merchant.isEmpty {
            await guessCategory(for: merchant)
        }

        if let merchant, !merchant.isEmpty {
            await refreshMerchantLogo()
        } else {
            merchantLogoData = nil
        }
    }

    @discardableResult
    private func selectCategoryByName(_ name: String) -> Bool {
        let needle = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return false }
        guard let match = categoriesForCurrentKind.first(
            where: { !$0.isSystem && $0.name.lowercased() == needle }
        ) else { return false }
        selectCategory(
            categoryId: match.parentId ?? match.id,
            subcategoryId: match.parentId == nil ? nil : match.id
        )
        return true
    }

    func refreshMerchantLogo() async {
        let query = BrandDomainGuesser.logoQuery(for: merchantName)
            ?? BrandDomainGuesser.logoQuery(for: comment)
            ?? BrandDomainGuesser.logoQuery(for: scannedOriginalMerchantName)
        guard let query else {
            merchantLogoData = nil
            return
        }
        merchantLogoData = await deps.logoProvider().logo(forBrand: query)
    }

    func categorizeFromComment() async {
        await guessCategory(for: comment)
    }

    private func guessCategory(for merchant: String) async {
        let trimmed = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, selectedCategoryId == Category.uncategorizedId else { return }

        let rules: [MerchantCategoryRule]
        if deps.isStoreReady {
            rules = (try? await deps.merchants.allMerchantCategoryRules(workspaceId: selectedAccount?.workspaceId)) ?? []
        } else {
            rules = []
        }
        let categorizer = TransactionCategorizer.Rolyn(userRules: rules, categories: categories)
        let result = categorizer.categorize(transaction: TransactionCategorizationInput(
            rawMerchantDescription: trimmed,
            kind: .expense
        ))
        scannedMerchantId = result.merchant?.id

        if let named = categoryMatchingMerchant(trimmed) {
            selectCategory(
                categoryId: named.parentId ?? named.id,
                subcategoryId: named.parentId == nil ? nil : named.id
            )
            return
        }
        guard result.source != .fallback,
              categoriesForCurrentKind.contains(where: { $0.id == (result.subcategoryId ?? result.categoryId) })
        else { return }
        selectCategory(categoryId: result.categoryId, subcategoryId: result.subcategoryId)
    }

    private func categoryMatchingMerchant(_ merchant: String) -> Category? {
        let normalizer = MerchantNormalizer()
        let needle = normalizer.normalize(merchant)
        guard !needle.isEmpty else { return nil }
        let matches = categoriesForCurrentKind.filter { category in
            !category.isSystem && normalizer.normalize(category.name) == needle
        }
        return matches.first { $0.parentId != nil } ?? matches.first
    }

    func makeSplitTransactions(
        items: [ScannedLineItem],
        currency: Currency,
        merchant: String?,
        date: Date
    ) -> [Transaction] {
        guard let account = selectedAccount else { return [] }
        let categorizer = TransactionCategorizer.Rolyn(categories: categories)
        let merchantResult = merchant.map {
            categorizer.categorize(transaction: TransactionCategorizationInput(
                rawMerchantDescription: $0, kind: .expense
            ))
        }
        let note = merchant?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return items.compactMap { item in
            guard let money = Money(
                validating: item.amount.decimalValue,
                currency: account.currency
            ), money.amountMinor > 0 else { return nil }

            let itemResult = categorizer.categorize(transaction: TransactionCategorizationInput(
                rawMerchantDescription: item.name, kind: .expense
            ))
            let chosen = itemResult.source != .fallback ? itemResult : (merchantResult ?? itemResult)

            return Transaction(
                id: UUID(),
                money: money,
                kind: .expense,
                date: date,
                accountId: account.id,
                categoryId: chosen.categoryId,
                subcategoryId: chosen.subcategoryId,
                merchantId: merchantResult?.merchant?.id,
                originalMerchantName: note.isEmpty ? nil : note,
                categorizationSource: .automatic,
                categorizationConfidence: chosen.confidence,
                comment: note.isEmpty ? item.name : "\(note) · \(item.name)",
                needsReview: true,
                recurringRuleId: nil,
                importKey: nil
            )
        }
    }

    func swapTransferAccounts() {
        guard let sourceId = selectedAccount?.id,
              let destinationId = selectedDestinationAccount?.id
        else { return }
        selectedAccountId = destinationId
        selectedDestinationAccountId = sourceId
    }

    func makeTransaction() -> Transaction? {
        guard canSave, let account = selectedAccount else { return nil }
        guard let money = Money(
            validating: engine.committedValue,
            currency: account.currency
        ), money.amountMinor > 0 else { return nil }
        let transactionKind: TransactionKind
        switch kind {
        case .expense:
            transactionKind = .expense
        case .income:
            transactionKind = .income
        case .transfer:
            guard let destination = selectedDestinationAccount else { return nil }
            transactionKind = .transfer(toAccountId: destination.id)
        }

        let selected = selectedCategory
        let categoryId: UUID?
        let subcategoryId: UUID?
        if kind == .transfer {
            categoryId = nil
            subcategoryId = nil
        } else if let parentId = selected?.parentId {
            categoryId = parentId
            subcategoryId = selected?.id
        } else {
            categoryId = selected?.id ?? selectedCategoryId
            subcategoryId = nil
        }
        let categoryChanged = editingTransaction.map {
            $0.categoryId != categoryId || $0.subcategoryId != subcategoryId
        } ?? true
        let source: CategorizationSource = if alwaysUseForMerchant && editingTransaction?.merchantId != nil {
            .userMerchantRule
        } else if categoryChanged {
            .userTransactionOverride
        } else {
            editingTransaction?.categorizationSource ?? .userTransactionOverride
        }
        let confidence = categoryChanged
            ? CategorizationConfidence.high
            : (editingTransaction?.categorizationConfidence ?? .high)

        let enteredName = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedComment: String
        if let editingTransaction,
           enteredName == (editingTransaction.displayTitle() ?? editingTransaction.comment)
               .trimmingCharacters(in: .whitespacesAndNewlines) {
            savedComment = editingTransaction.comment
        } else {
            savedComment = enteredName
        }

        return Transaction(
            id: editingTransaction?.id ?? UUID(),
            money: money,
            kind: transactionKind,
            date: date,
            accountId: account.id,
            categoryId: categoryId,
            subcategoryId: subcategoryId,
            merchantId: editingTransaction?.merchantId ?? scannedMerchantId,
            originalMerchantName: editingTransaction?.originalMerchantName ?? scannedOriginalMerchantName,
            categorizationSource: source,
            categorizationConfidence: confidence,
            comment: savedComment,
            needsReview: editingTransaction == nil ? scannedNeedsReview : false,
            recurringRuleId: editingTransaction?.recurringRuleId,
            importKey: editingTransaction?.importKey,
            received: receivedMoney
        )
    }

    func selectCategory(categoryId: UUID, subcategoryId: UUID?) {
        selectedCategoryId = subcategoryId ?? categoryId
        expandedRootCategoryId = subcategoryId == nil ? nil : categoryId
    }

    func persistMerchantRuleIfNeeded(for transaction: Transaction) async {
        guard let merchantId = transaction.merchantId, deps.isStoreReady else { return }
        let store = deps.merchants
        do {
            if alwaysUseForMerchant, let categoryId = transaction.categoryId {
                try await store.saveMerchantCategoryRule(
                    merchantId: merchantId,
                    categoryId: categoryId,
                    subcategoryId: transaction.subcategoryId,
                    createdAt: deps.clock.now,
                    workspaceId: selectedAccount?.workspaceId
                )
                hadMerchantRule = true
            } else if hadMerchantRule {
                try await store.deleteMerchantCategoryRule(merchantId: merchantId, workspaceId: selectedAccount?.workspaceId)
                hadMerchantRule = false
            }
        } catch {
            Self.log.error("merchant rule persist failed: \(String(describing: error))")
        }
    }

    func canAddRecurring() async -> Bool {
        guard !FreeTier.isPro() else { return true }
        guard deps.isStoreReady, let scope = try? await deps.activeScope() else { return false }
        let ids = Set(scope.accounts.map(\.id))
        let rules = (try? await deps.recurringRules.all().filter { ids.contains($0.accountId) }.count) ?? 0
        let subscriptions = (try? await deps.subscriptions.subscriptionItems(workspaceId: scope.workspace.id).count) ?? 0
        return rules + subscriptions < FreeTier.recurringPayments
    }

    func saveRecurringRuleIfNeeded(for transaction: Transaction) async {
        guard recurrence != .none, editingTransaction == nil, deps.isStoreReady else { return }
        if case .transfer = transaction.kind { return }
        let calendar = Calendar(identifier: .gregorian)
        let day = calendar.component(.day, from: transaction.date)
        let schedule: RecurringRule.Schedule
        switch recurrence {
        case .none:
            return
        case .monthly:
            schedule = .monthly(day: day)
        case .yearly:
            schedule = .yearly(month: calendar.component(.month, from: transaction.date), day: day)
        }
        let name = transaction.comment.isEmpty
            ? (selectedCategory?.name ?? "Recurring")
            : transaction.comment
        let rule = RecurringRule(
            id: UUID(),
            name: name,
            money: transaction.money,
            kind: transaction.kind,
            accountId: transaction.accountId,
            categoryId: transaction.categoryId,
            comment: transaction.comment,
            schedule: schedule,
            nextFireDate: RecurringEngine.next(
                after: transaction.date, schedule: schedule, calendar: calendar
            )
        )
        do {
            try await deps.recurringRules.save(rule)
        } catch {
            Self.log.error("recurring rule persist failed: \(String(describing: error))")
        }
    }

    private var requiredCategoryKind: CategoryKind {
        kind == .income ? .income : .expense
    }

    var pickerCategoryKind: CategoryKind { requiredCategoryKind }

    private func normalizeSelectedCategory() {
        guard kind != .transfer else { return }
        guard let selected = categories.first(where: { $0.id == selectedCategoryId }) else {
            selectedCategoryId = Category.uncategorizedId
            expandedRootCategoryId = nil
            return
        }
        guard selected.isSystem || selected.kind == .both || selected.kind == requiredCategoryKind else {
            selectedCategoryId = Category.uncategorizedId
            expandedRootCategoryId = nil
            return
        }
        if let expandedRootCategoryId,
           !categoriesForCurrentKind.contains(where: { $0.id == expandedRootCategoryId }) {
            self.expandedRootCategoryId = nil
        }
    }

    private func normalizeDestinationAccount() {
        guard kind == .transfer else { return }
        if let destination = selectedDestinationAccount, destination.id != selectedAccount?.id { return }
        let options = destinationAccounts
        selectedDestinationAccountId = (options.first { $0.currency == selectedAccount?.currency } ?? options.first)?.id
    }
}
