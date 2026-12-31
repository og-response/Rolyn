import SwiftUI

struct OnboardingBalance: View {
    @Bindable var model: OnboardingModel

    @State private var entry: CalculatorEngine
    @State private var showsCurrencyPicker = false

    init(model: OnboardingModel) {
        self.model = model
        let saved = Money(validating: model.draft.balance, currency: model.settings.mainCurrency)
        _entry = State(initialValue: saved.map { $0.amountMinor > 0 ? CalculatorEngine(magnitudeOf: $0) : .init() } ?? .init())
    }

    private var currency: Currency { model.settings.mainCurrency }

    var body: some View {
        GeometryReader { proxy in
            let metrics = EntryMetrics(height: proxy.size.height + proxy.safeAreaInsets.top + DS.Size.iconButton)
            VStack(spacing: 0) {
                OnboardingQuestion(title: model.draft.wallet.question, detail: "A round number is fine.\nYou can add other accounts later.")
                    .padding(.top, DS.Spacing.l)
                TypedAmount(entry: entry, currency: currency)
                chips
                EntryKeypad(
                    keyHeight: metrics.key,
                    decimalSeparator: CalculatorEngine.decimalSeparator(for: currency),
                    hasOperations: false,
                    onKey: press
                )
                .equatable()
                .padding(.top, DS.Spacing.l)
                OnboardingContinue(model: model)
                    .padding(.top, DS.Spacing.m)
                    .padding(.bottom, DS.Spacing.s)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .frame(maxWidth: OnboardingLayout.width)
            .frame(maxWidth: .infinity)
        }
        .typesAmount(press)
        .sheet(isPresented: $showsCurrencyPicker) {
            NavigationStack {
                CurrencyPickerView(currency: Binding(
                    get: { model.settings.mainCurrency },
                    set: { model.settings.mainCurrency = $0 }
                ))
            }
        }
    }

    private var chips: some View {
        ControlGlassGroup(spacing: DS.Spacing.s) {
            HStack(spacing: DS.Spacing.s) {
                Button { showsCurrencyPicker = true } label: {
                    EntryChip(systemName: "dollarsign.arrow.circlepath", title: currency.code)
                }
                .accessibilityLabel("Currency")
                .accessibilityValue(CurrencyCatalog.entry(for: currency.code)?.name ?? currency.code)
                .accessibilityIdentifier("onboarding.currency")
                .entryChipGlass()

                Menu {
                    Picker("Account", selection: $model.draft.wallet) {
                        ForEach(OnboardingDraft.Wallet.allCases) { wallet in
                            Label(wallet.title, systemImage: wallet.icon).tag(wallet)
                        }
                    }
                } label: {
                    EntryChip(systemName: model.draft.wallet.icon, title: model.draft.wallet.title)
                }
                .accessibilityLabel("Account")
                .accessibilityValue(model.draft.wallet.title)
                .accessibilityIdentifier("onboarding.wallet")
                .entryChipGlass()
            }
            .buttonStyle(.plain)
        }
        .frame(height: DS.Size.iconButton)
    }

    private func press(_ key: EntryKeypad.Key) {
        entry.press(key)
        model.draft.balance = entry.committedValue
    }
}

struct TypedAmount: View {
    let entry: CalculatorEngine
    let currency: Currency
    var role = DS.Font.Role.entry

    var body: some View {
        let text = Formatters.typed(entry, currency: currency)
        Color.clear
            .overlay {
                Text(text)
                    .font(DS.Font.role(role))
                    .tracking(-1.6)
                    .monospacedDigit()
                    .foregroundStyle(entry.committedValue == 0 ? DS.Colors.textTertiary : DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Amount")
            .accessibilityValue(text)
            .accessibilityIdentifier("onboarding.amount")
    }
}

extension CalculatorEngine {
    mutating func press(_ key: EntryKeypad.Key) {
        switch key {
        case .digit(let digit): inputDigit(digit)
        case .comma: inputComma()
        case .backspace: backspace()
        case .operation(let operation): apply(operation)
        }
    }
}

private struct HardwareKeys: ViewModifier {
    let onKey: (EntryKeypad.Key) -> Void

    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(phases: [.down, .repeat]) { press in
                guard let key = Self.key(press) else { return .ignored }
                onKey(key)
                return .handled
            }
            .onAppear { isFocused = true }
    }

    private static func key(_ press: KeyPress) -> EntryKeypad.Key? {
        if press.key == .delete { return .backspace }
        if press.characters == "." || press.characters == "," { return .comma }
        guard press.characters.count == 1, let digit = press.characters.first?.wholeNumberValue,
              (0...9).contains(digit) else { return nil }
        return .digit(digit)
    }
}

extension View {
    func typesAmount(_ onKey: @escaping (EntryKeypad.Key) -> Void) -> some View {
        modifier(HardwareKeys(onKey: onKey))
    }
}
