import SwiftUI

struct AccountFormView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var viewModel: AccountFormViewModel
    @State private var currency: Currency
    @State private var balanceMinor: Int
    @State private var includeInBalance: Bool
    @State private var showIconPicker = false

    private let onSave: (Account) -> Void

    init(
        account: Account?,
        currentBalanceMinor: Int?,
        draft: Account,
        logos: any LogoProvider,
        onSave: @escaping (Account) -> Void
    ) {
        let source = account ?? draft
        let viewModel = AccountFormViewModel(
            account: account,
            currentBalanceMinor: currentBalanceMinor,
            draft: draft,
            logos: logos
        )
        self.onSave = onSave
        _viewModel = State(initialValue: viewModel)
        _currency = State(initialValue: source.currency)
        _balanceMinor = State(initialValue: viewModel.openingBalanceMinor)
        _includeInBalance = State(initialValue: source.includeInBalance)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(spacing: 0) {
                        avatar
                            .padding(.top, 20)

                        nameField
                            .padding(.top, 24)

                        settingsCard
                            .padding(.top, 38)

                        includeCard
                            .padding(.top, 38)

                        Text("If disabled, the account balance will only be included in analytics, but not in the total balance.")
                            .font(DS.Font.system(size: 14))
                            .foregroundStyle(DS.Colors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle(viewModel.isNew ? "New account" : "Edit account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        toolbarGlyph("xmark", tint: DS.Colors.textPrimary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { commit() } label: {
                        toolbarGlyph(
                            "checkmark",
                            tint: viewModel.canSave ? DS.Colors.textPrimary : DS.Colors.textDisabled
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!viewModel.canSave)
                    .accessibilityLabel("Save")
                }
            }
            .sheet(isPresented: $showIconPicker) {
                AccountIconPicker(
                    icon: Binding(
                        get: { viewModel.icon },
                        set: { viewModel.selectIcon($0) }
                    ),
                    colorHex: Binding(
                        get: { viewModel.iconColorHex },
                        set: { viewModel.selectIconColor($0) }
                    )
                )
            }
        }
    }

    private static let avatarSide: CGFloat = 76

    private var avatar: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topTrailing) {
                avatarPager

                Button {
                    showIconPicker = true
                    HapticsEngine.shared.keyTap()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(DS.Font.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .frame(width: 34, height: 34)
                        .dsGlass(in: Circle(), interactive: true, tint: badgeColor.opacity(0.28))
                        .overlay(Circle().strokeBorder(DS.Colors.background, lineWidth: 3))
                        .offset(x: 4, y: -4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Change account icon")
            }

            pageDots
                .opacity(viewModel.hasLogo ? 1 : 0)
                .allowsHitTesting(viewModel.hasLogo)
        }
        .animation(DS.Motion.snappy, value: viewModel.hasLogo)
    }

    private var badgeColor: Color {
        viewModel.avatarPage == .logo && viewModel.hasLogo
            ? DS.Colors.green
            : Color(hex: 0x4A4A4F)
    }

    private var avatarPager: some View {
        TabView(selection: Binding(
            get: { viewModel.avatarPage },
            set: { viewModel.avatarPage = $0 }
        )) {
            iconAvatar
                .tag(AccountFormViewModel.Avatar.icon)
            if viewModel.hasLogo {
                logoAvatar
                    .tag(AccountFormViewModel.Avatar.logo)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(width: Self.avatarSide, height: Self.avatarSide)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
        .onTapGesture {
            showIconPicker = true
            HapticsEngine.shared.keyTap()
        }
    }

    @ViewBuilder
    private var logoAvatar: some View {
        if let data = viewModel.logoData, let image = UIImage(data: data) {
            BrandLogoImage(image: image, size: Self.avatarSide)
        }
    }

    @ViewBuilder
    private var iconAvatar: some View {
        if let icon = viewModel.icon {
            CategoryAvatar(
                imageData: nil,
                icon: icon,
                colorHex: viewModel.iconColorHex,
                size: Self.avatarSide,
                cornerRadius: DS.Radius.card
            )
        } else {
            Image(systemName: viewModel.hasLogo ? "photo.badge.checkmark" : "photo")
                .font(DS.Font.system(size: 26, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(width: Self.avatarSide, height: Self.avatarSide)
                .dsGlass(
                    in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous),
                    interactive: false,
                    tint: Color.gray.opacity(0.18)
                )
        }
    }

    private var pageDots: some View {
        HStack(spacing: 6) {
            ForEach(AccountFormViewModel.Avatar.allCases, id: \.rawValue) { page in
                let isActive = viewModel.avatarPage == page
                Button {
                    withAnimation(DS.Motion.snappy) { viewModel.avatarPage = page }
                    HapticsEngine.shared.keyTap()
                } label: {
                    Capsule()
                        .fill(isActive ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                        .frame(width: isActive ? 18 : 6, height: 6)
                        .frame(width: 28, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .animation(DS.Motion.snappy, value: viewModel.avatarPage)
    }

    private func toolbarGlyph(_ systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(DS.Font.system(size: 16, weight: .semibold))
            .foregroundStyle(tint)
    }

    private var nameField: some View {
        HStack(spacing: 10) {
            TextField(
                "",
                text: Binding(get: { viewModel.name }, set: { viewModel.name = $0 }),
                prompt: Text("Account name").foregroundStyle(DS.Colors.textSecondary)
            )
            .font(DS.Font.system(size: 17))
            .foregroundStyle(DS.Colors.textPrimary)
            .autocorrectionDisabled()

            if !viewModel.name.isEmpty {
                Button {
                    viewModel.name = ""
                    viewModel.dropLogo()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(DS.Font.system(size: 17))
                        .foregroundStyle(DS.Colors.textDisabled)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 46)
        .dsGlass(
            in: RoundedRectangle(cornerRadius: DS.Radius.pill, style: .continuous),
            interactive: true
        )
    }


    private var settingsCard: some View {
        VStack(spacing: 0) {
            NavigationLink {
                BalanceInputView(
                    amountMinor: $balanceMinor,
                    currency: currency
                )
            } label: {
                settingRow(
                    icon: "number",
                    iconBackground: LinearGradient(
                        colors: [Color(hex: 0xA8A8AE), Color(hex: 0x86868B)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    title: "Balance",
                    value: Formatters.money(minor: balanceMinor, currency: currency)
                )
            }
            .buttonStyle(.plain)

            Divider()
                .overlay(DS.Colors.separator)
                .padding(.leading, 60)

            NavigationLink {
                CurrencyPickerView(currency: $currency)
            } label: {
                settingRow(
                    icon: "banknote.fill",
                    iconBackground: LinearGradient(
                        colors: [Color(hex: 0x4ADE6E), Color(hex: 0x2FA84C)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    title: "Currency",
                    value: currency.code
                )
            }
            .buttonStyle(.plain)
        }
        .dsSurfaceCard(cornerRadius: DS.Radius.pill)
    }

    private func settingRow(
        icon: String,
        iconBackground: some ShapeStyle,
        title: String,
        value: String
    ) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(iconBackground, in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
                .dsGlass(
                    in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous),
                    interactive: false,
                    tint: DS.Colors.leafSoft
                )
            Text(title)
                .font(DS.Font.system(size: 17, weight: .medium))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer()
            Text(value)
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textSecondary)
            Image(systemName: "chevron.right")
                .font(DS.Font.system(size: 14, weight: .semibold))
                .foregroundStyle(DS.Colors.textTertiary)
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .contentShape(Rectangle())
    }


    private var includeCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "chart.pie.fill")
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(width: 30, height: 30)
                .dsGlass(
                    in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous),
                    interactive: false,
                    tint: DS.Colors.blue.opacity(0.24)
                )
            Text("Include in balance")
                .font(DS.Font.system(size: 17, weight: .medium))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer()
            Toggle("", isOn: $includeInBalance)
                .labelsHidden()
                .tint(DS.Colors.leaf)
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .dsSurfaceCard(cornerRadius: DS.Radius.pill)
    }


    private func commit() {
        let account = viewModel.makeAccount(
            currency: currency,
            balanceMinor: balanceMinor,
            includeInBalance: includeInBalance
        )
        HapticsEngine.shared.saved()
        onSave(account)
        dismiss()
    }
}

private struct BalanceInputView: View {
    @Binding var amountMinor: Int
    let currency: Currency

    @Environment(\.dismiss) private var dismiss
    @State private var engine = CalculatorEngine()
    @State private var isNegative = false
    @State private var currentBalanceText = ""
    @Namespace private var signNamespace

    var body: some View {
        ZStack {
            AuraBackground()
            VStack(spacing: 0) {
                signSegment
                    .padding(.top, 8)

                Spacer(minLength: 16)

                amountDisplay
                if !currentBalanceText.isEmpty {
                    Text("Current balance: \(currentBalanceText)")
                        .font(DS.Font.system(size: 14, weight: .medium))
                        .foregroundStyle(DS.Colors.textTertiary)
                        .padding(.top, 8)
                }

                Spacer(minLength: 16)

                NumberPad(engine: $engine, decimalSeparator: CalculatorEngine.decimalSeparator(for: currency))
                saveButton
                    .padding(.top, 14)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.bottom, 10)
        }
        .navigationTitle("Balance")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(DS.Font.system(size: 16, weight: .semibold))
                        .foregroundStyle(DS.Colors.textPrimary)
                }
                .accessibilityLabel("Close")
            }
        }
        .onAppear { restoreFromBinding() }
    }

    private var amountDisplay: some View {
        HStack(alignment: .lastTextBaseline, spacing: 8) {
            if isNegative {
                Text("−")
                    .font(DS.Font.system(size: 48, weight: .bold, design: .rounded))
                    .foregroundStyle(DS.Colors.textPrimary)
            }
            Text(engine.displayText(decimal: CalculatorEngine.decimalSeparator(for: currency)))
                .font(DS.Font.system(size: 48, weight: .bold, design: .rounded))
                .foregroundStyle(DS.Colors.textPrimary)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text(CurrencyCatalog.symbol(for: currency))
                .font(DS.Font.system(size: 22, weight: .semibold, design: .rounded))
                .foregroundStyle(DS.Colors.textDisabled)
        }
    }

    private var signSegment: some View {
        DSGlassGroup(spacing: 0) {
            HStack(spacing: 0) {
                signSegmentButton(title: "Positive", active: !isNegative) { isNegative = false }
                signSegmentButton(title: "Negative", active: isNegative) { isNegative = true }
            }
            .padding(4)
            .animation(DS.Motion.snappy, value: isNegative)
        }
        .dsGlassCapsule(interactive: false, tint: DS.Colors.card.opacity(0.14))
        .overlay { Capsule().strokeBorder(DS.Colors.separator, lineWidth: 1) }
    }

    private func signSegmentButton(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            HapticsEngine.shared.keyTap()
        } label: {
            Text(title)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(active ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 42)
                .contentShape(Capsule())
                .dsGlassCapsuleID(
                    isNegative,
                    in: signNamespace,
                    active: active,
                    tint: DS.Colors.leafSoft
                )
        }
        .buttonStyle(.plain)
    }

    private var saveButton: some View {
        Button { apply() } label: {
            Text("Save")
        }
        .buttonStyle(.dsPrimary)
        .disabled(convertedMagnitude == nil)
    }

    private func restoreFromBinding() {
        currentBalanceText = Formatters.money(minor: amountMinor, currency: currency)
        isNegative = amountMinor < 0
        engine = CalculatorEngine(magnitudeOf: Money(amountMinor: amountMinor, currency: currency))
    }

    private func apply() {
        guard let magnitude = convertedMagnitude else { return }
        amountMinor = isNegative ? -magnitude : magnitude
        dismiss()
    }

    private var convertedMagnitude: Int? {
        guard let money = Money(validating: engine.committedValue, currency: currency),
              money.amountMinor >= 0 else { return nil }
        return money.amountMinor
    }
}

struct CurrencyPickerView: View {
    @Binding var currency: Currency
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""

    private static let codeColumn: CGFloat = 44

    var body: some View {
        ZStack {
            AuraBackground()
            VStack(spacing: 12) {
                searchField
                results
            }
            .padding(.top, 12)
        }
        .navigationTitle("Currency")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var groups: [CurrencyCatalog.Group] {
        CurrencyCatalog.groups(matching: query)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textTertiary)
            TextField(
                "",
                text: $query,
                prompt: Text("Search code or name…").foregroundStyle(DS.Colors.textSecondary)
            )
            .font(DS.Font.system(size: 16))
            .foregroundStyle(DS.Colors.textPrimary)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)

            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(DS.Font.system(size: 15))
                        .foregroundStyle(DS.Colors.textDisabled)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .dsGlassCapsule(interactive: true)
        .padding(.horizontal, DS.Spacing.margin)
    }

    @ViewBuilder
    private var results: some View {
        let matches = groups
        if matches.isEmpty {
            VStack {
                Spacer()
                Text("Nothing found")
                    .font(DS.Font.system(size: 15))
                    .foregroundStyle(DS.Colors.textTertiary)
                Spacer()
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(matches) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title)
                                .font(DS.Font.system(size: 14))
                                .foregroundStyle(DS.Colors.textSecondary)
                            ForEach(group.entries) { entry in
                                row(entry)
                            }
                        }
                    }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func row(_ entry: CurrencyCatalog.Entry) -> some View {
        Button {
            currency = entry.currency
            HapticsEngine.shared.keyTap()
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Text(entry.code)
                    .font(DS.Font.system(size: 17, weight: .medium))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .frame(width: Self.codeColumn, alignment: .leading)
                Text(entry.name)
                    .font(DS.Font.system(size: 15))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if !entry.symbol.isEmpty {
                    Text(entry.symbol)
                        .font(DS.Font.system(size: 16, weight: .medium))
                        .foregroundStyle(DS.Colors.textTertiary)
                }
                if entry.currency == currency {
                    Image(systemName: "checkmark")
                        .font(DS.Font.system(size: 15, weight: .bold))
                        .foregroundStyle(DS.Colors.green)
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 56)
            .dsSurfaceCard(cornerRadius: DS.Radius.field)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct AccountIconPicker: View {
    @Binding var icon: String?
    @Binding var colorHex: UInt32
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Color")
                            .font(DS.Font.system(size: 14))
                            .foregroundStyle(DS.Colors.textSecondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 8), spacing: 10) {
                            ForEach(CatalogPresets.colors, id: \.self) { value in
                                Button {
                                    colorHex = value
                                    HapticsEngine.shared.keyTap()
                                } label: {
                                    Circle()
                                        .fill(Color(hex: value))
                                        .frame(height: 34)
                                        .overlay(Circle().strokeBorder(.white, lineWidth: value == colorHex ? 2.5 : 0))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Text("Icon")
                            .font(DS.Font.system(size: 14))
                            .foregroundStyle(DS.Colors.textSecondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                            ForEach(CatalogPresets.accountIcons, id: \.self) { symbol in
                                Button {
                                    icon = symbol
                                    HapticsEngine.shared.keyTap()
                                } label: {
                                    CatalogIconPickerTile(
                                        systemName: symbol,
                                        isSelected: symbol == icon,
                                        colorHex: colorHex
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 16)
                    .padding(.bottom, 32)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Account icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(DS.Colors.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct NumberPad: View {
    @Binding var engine: CalculatorEngine
    var decimalSeparator = ","

    private let rows: [[String]] = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], [",", "0", "⌫"]]

    var body: some View {
        VStack(spacing: 8) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(row, id: \.self) { key in
                        Button {
                            press(key)
                            HapticsEngine.shared.keyTap()
                        } label: {
                            Group {
                                if key == "⌫" {
                                    Image(systemName: "delete.left").font(DS.Font.system(size: 19, weight: .medium))
                                } else {
                                    Text(key == "," ? decimalSeparator : key).font(DS.Font.system(size: 23, weight: .semibold))
                                }
                            }
                            .foregroundStyle(DS.Colors.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(
                                RoundedRectangle(cornerRadius: DS.Radius.key, style: .continuous)
                                    .fill(DS.Colors.keypadKey)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.key, style: .continuous)
                                    .strokeBorder(DS.Colors.hairline, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.dsPressable)
                    }
                }
            }
        }
    }

    private func press(_ key: String) {
        switch key {
        case "⌫": engine.backspace()
        case ",": engine.inputComma()
        default:
            if let digit = Int(key) { engine.inputDigit(digit) }
        }
    }
}
