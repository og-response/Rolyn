import SwiftUI

struct ReceiptScanView: View {
    @State private var viewModel: ReceiptScanViewModel
    @State private var showDatePicker = false
    @State private var showCategories = false
    @FocusState private var focus: Field?

    @Bindable private var entry: AddTransactionViewModel
    private let onConfirm: (ReceiptScanResult) -> Void
    private let onCancel: () -> Void

    private enum Field { case merchant, amount }

    init(
        entry: AddTransactionViewModel,
        now: Date,
        onConfirm: @escaping (ReceiptScanResult) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _viewModel = State(initialValue: ReceiptScanViewModel(
            defaultCurrency: entry.selectedAccount?.currency ?? AppSettings.shared.mainCurrency, now: now
        ))
        self.entry = entry
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    var body: some View {
        ZStack {
            EntryBackdrop(viewModel: entry)
            switch viewModel.stage {
            case .capturing:
                DocumentScannerView(
                    onFinish: { images in Task { await viewModel.recognize(images) } },
                    onCancel: onCancel,
                    onError: { viewModel.fail($0) }
                )
                .ignoresSafeArea()
            case .recognizing:
                recognizingView
            case .review:
                reviewView
                    .task { await entry.beginScanReview(viewModel.receipt) }
            case .failed:
                failedView
            }
        }
        .animation(DS.Motion.appear, value: viewModel.stage)
    }

    private var reviewView: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.m) {
                hero
                if !viewModel.lineItems.isEmpty { itemsCard }
                filingCard
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.bottom, DS.Spacing.m)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .safeAreaBar(edge: .top) { header(title: "Receipt", canRescan: true) }
        .safeAreaBar(edge: .bottom) { confirmButton }
        .keyboardDoneButton()
        .sheet(isPresented: $showDatePicker) {
            DatePicker("", selection: $viewModel.date, in: ...Date(), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(DS.Colors.accent)
                .padding()
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showCategories) { categoryPicker }
    }

    private var hero: some View {
        VStack(spacing: DS.Spacing.s) {
            avatar(entry.selectedCategory, size: Self.heroTile)
                .accessibilityHidden(true)

            TextField(
                "", text: $viewModel.merchant,
                prompt: Text("Shop name").foregroundStyle(DS.Colors.textTertiary)
            )
            .font(DS.Font.role(.headline))
            .foregroundStyle(DS.Colors.textPrimary)
            .multilineTextAlignment(.center)
            .submitLabel(.done)
            .focused($focus, equals: .merchant)
            .accessibilityLabel("Shop")
            .accessibilityIdentifier("receipt.merchant")

            amountField

            Button { showDatePicker = true } label: {
                EntryChip(systemName: "calendar", title: dateText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Date")
            .accessibilityValue(dateText)
            .accessibilityIdentifier("receipt.date")
            .entryChipGlass()
        }
    }

    private static let heroTile: CGFloat = 64

    private var amountField: some View {
        let symbol = Text(CurrencyCatalog.symbol(for: viewModel.currency))
        let leads = Formatters.symbolLeads(viewModel.currency)
        return HStack(alignment: .firstTextBaseline, spacing: leads ? 0 : DS.Spacing.s) {
            if leads { symbol }
            TextField("", text: $viewModel.amountText, prompt: Text("0").foregroundStyle(DS.Colors.textTertiary))
                .keyboardType(.decimalPad)
                .fixedSize()
                .focused($focus, equals: .amount)
                .accessibilityLabel("Amount")
                .accessibilityIdentifier("receipt.amount")
            if !leads { symbol }
        }
        .font(DS.Font.role(.hero))
        .tracking(-1.6)
        .monospacedDigit()
        .foregroundStyle(DS.Colors.textPrimary)
        .contentShape(Rectangle())
        .onTapGesture { focus = .amount }
    }

    private var dateText: String {
        "\(Formatters.weekday(viewModel.date)), \(Formatters.dayMonth(viewModel.date))"
    }

    private var itemsCard: some View {
        VStack(spacing: 0) {
            ForEach(viewModel.lineItems) { item in
                line(Self.title(item), money: item.amount)
            }
            if viewModel.subtotal != nil || viewModel.tax != nil {
                RowSeparator(leadingInset: 0)
                    .padding(.vertical, DS.Spacing.s)
                if let subtotal = viewModel.subtotal { line("Subtotal", money: subtotal, isQuiet: true) }
                if let tax = viewModel.tax { line("Tax", money: tax, isQuiet: true) }
            }
        }
        .padding(.horizontal, DS.Spacing.m)
        .padding(.vertical, DS.Spacing.s)
        .dsSurfaceCard()
    }

    private func line(_ title: String, money: Money, isQuiet: Bool = false) -> some View {
        HStack(spacing: DS.Spacing.m) {
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(Formatters.money(minor: money.amountMinor, currency: money.currency))
                .monospacedDigit()
                .fixedSize()
        }
        .font(DS.Font.role(isQuiet ? .caption : .body))
        .foregroundStyle(isQuiet ? DS.Colors.textSecondary : DS.Colors.textPrimary)
        .frame(height: DS.Spacing.xl)
        .accessibilityElement(children: .combine)
    }

    private var filingCard: some View {
        VStack(spacing: 0) {
            if !splits {
                Button { showCategories = true } label: {
                    filingRow(entry.selectedCategory?.name ?? "Category") {
                        avatar(entry.selectedCategory, size: DS.Size.childIcon)
                    }
                }
                .buttonStyle(.dsRow)
                .accessibilityLabel("Category")
                .accessibilityValue(entry.selectedCategory?.name ?? "")
                .accessibilityIdentifier("receipt.category")
                RowSeparator(leadingInset: Self.rowInset)
            }

            Menu {
                Picker("Account", selection: Binding(
                    get: { entry.selectedAccount?.id },
                    set: { entry.selectedAccountId = $0 }
                )) {
                    ForEach(entry.accounts) { account in
                        Text(account.name).tag(Optional(account.id))
                    }
                }
            } label: {
                filingRow(entry.selectedAccount?.name ?? "Account") {
                    CategoryAvatar(
                        imageData: entry.selectedAccount?.imageData,
                        icon: entry.selectedAccount.flatMap { $0.iconAsset.isEmpty ? nil : $0.iconAsset } ?? "creditcard",
                        colorHex: entry.selectedAccount?.iconColorHex ?? 0x8E8E93,
                        size: DS.Size.childIcon
                    )
                }
            }
            .accessibilityLabel("Account")
            .accessibilityValue(entry.selectedAccount?.name ?? "")
            .accessibilityIdentifier("receipt.account")

            if canSplit {
                RowSeparator(leadingInset: Self.rowInset)
                splitToggle
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .dsSurfaceCard()
        .animation(DS.Motion.snappy, value: splits)
    }

    private static let rowHeight: CGFloat = 56
    private static let rowInset = DS.Spacing.m + DS.Size.childIcon + DS.Spacing.m

    private func filingRow<Icon: View>(_ title: String, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: DS.Spacing.m) {
            icon()
            Text(title)
                .font(DS.Font.role(.headline))
                .foregroundStyle(DS.Colors.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(DS.Font.role(.caption))
                .foregroundStyle(DS.Colors.textTertiary)
        }
        .padding(.horizontal, DS.Spacing.m)
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
    }

    private var splitToggle: some View {
        Toggle(isOn: $viewModel.splitItems) {
            HStack(spacing: DS.Spacing.m) {
                CategoryAvatar(
                    imageData: nil, icon: "arrow.triangle.branch", colorHex: 0x8E8E93, size: DS.Size.childIcon
                )
                VStack(alignment: .leading, spacing: 0) {
                    Text("Separate expenses")
                        .font(DS.Font.role(.headline))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text("Each item becomes its own")
                        .font(DS.Font.role(.caption))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
            }
        }
        .tint(DS.Colors.green)
        .padding(.horizontal, DS.Spacing.m)
        .frame(height: Self.rowHeight)
        .accessibilityIdentifier("receipt.split")
    }

    private var matchesAccount: Bool { entry.selectedAccount?.currency == viewModel.currency }
    private var canSplit: Bool { viewModel.canSplit && matchesAccount }
    private var splits: Bool { canSplit && viewModel.splitItems }

    private var confirmTitle: String {
        if splits { return "Add \(viewModel.lineItems.count) expenses" }
        guard matchesAccount, let total = viewModel.total else { return "Continue" }
        return "Add \(Formatters.money(minor: total.amountMinor, currency: total.currency))"
    }

    private var confirmButton: some View {
        Button(confirmTitle) {
            focus = nil
            HapticsEngine.shared.action()
            onConfirm(splits ? viewModel.result() : .single(viewModel.confirmedReceipt()))
        }
        .buttonStyle(.dsPrimary)
        .monospacedDigit()
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.vertical, DS.Spacing.s)
        .accessibilityIdentifier("receipt.confirm")
    }

    private var categoryPicker: some View {
        CategoryPickerSheet(
            categories: entry.categoriesForCurrentKind,
            kind: entry.pickerCategoryKind,
            selectedCategoryId: entry.selectedRootCategory?.id,
            selectedSubcategoryId: entry.selectedSubcategory?.id,
            merchantName: entry.merchantName,
            alwaysUseForMerchant: $entry.alwaysUseForMerchant,
            onPick: { categoryId, subcategoryId in
                entry.selectCategory(categoryId: categoryId, subcategoryId: subcategoryId)
            }
        )
    }

    private func avatar(_ category: Category?, size: CGFloat) -> some View {
        CategoryAvatar(
            imageData: category.flatMap { BundledBrandLogos.data(for: $0.name) ?? $0.imageData },
            icon: category?.operationIcon ?? "cart.fill",
            colorHex: category?.colorHex ?? 0x8E8E93,
            size: size
        )
    }

    private func header(title: String, canRescan: Bool = false) -> some View {
        ZStack {
            Text(title)
                .font(DS.Font.role(.headline))
                .foregroundStyle(DS.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            GlassEffectContainer(spacing: DS.Spacing.s) {
                HStack {
                    EntryIconButton(systemName: "xmark", label: "Close", identifier: "receipt.close", action: onCancel)
                    Spacer()
                    if canRescan {
                        EntryIconButton(
                            systemName: "doc.viewfinder", label: "Scan again", identifier: "receipt.rescan"
                        ) { viewModel.retry() }
                    }
                }
            }
        }
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.vertical, DS.Spacing.s)
    }

    private var recognizingView: some View {
        VStack(spacing: DS.Spacing.m) {
            ProgressView()
                .controlSize(.large)
            Text("Reading the receipt…")
                .font(DS.Font.role(.headline))
                .foregroundStyle(DS.Colors.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var failedView: some View {
        VStack(spacing: DS.Spacing.l) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(DS.Font.role(.hero))
                .foregroundStyle(DS.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(viewModel.errorMessage ?? "Couldn't read the receipt")
                .font(DS.Font.role(.headline))
                .foregroundStyle(DS.Colors.textPrimary)
                .multilineTextAlignment(.center)
            Button("Try again") { viewModel.retry() }
                .buttonStyle(.dsPrimary)
        }
        .padding(.horizontal, DS.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top) { header(title: "Receipt") }
    }

    private static func title(_ item: ScannedLineItem) -> String {
        guard let quantity = item.quantity, quantity != 1 else { return item.name }
        guard quantity == quantity.rounded() else {
            return "\(item.name) ×\(String(format: "%g", quantity))"
        }
        return "\(item.name), \(Int(quantity)) pcs"
    }
}
