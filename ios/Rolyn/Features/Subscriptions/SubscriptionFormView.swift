import SwiftUI
import UIKit

struct SubscriptionFormView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var amount = ""
    @State private var cadence: Subscription.Cadence = .monthly
    @State private var date = Date()
    @State private var currency: Currency
    @State private var logoData: Data?
    @State private var isSearchingLogo = false
    @FocusState private var nameFocused: Bool

    private let logos: any LogoProvider
    let onSave: (String, Money, Subscription.Cadence, Date, Data?) -> Void

    init(
        defaultCurrency: Currency,
        logos: any LogoProvider,
        onSave: @escaping (String, Money, Subscription.Cadence, Date, Data?) -> Void
    ) {
        _currency = State(initialValue: defaultCurrency)
        self.logos = logos
        self.onSave = onSave
    }

    private var money: Money? {
        let cleaned = amount.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let value = Decimal(string: cleaned), value > 0 else { return nil }
        return Money(validating: value, currency: currency)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && money != nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuraBackground()
                ScrollView {
                    VStack(spacing: 20) {
                        avatar
                        VStack(spacing: 0) {
                            nameRow
                            separator
                            amountRow
                            separator
                            currencyRow
                            separator
                            cadenceRow
                            separator
                            dateRow
                        }
                        .dsSurfaceCard(cornerRadius: DS.Radius.card)
                    }
                    .padding(.horizontal, DS.Spacing.margin)
                    .padding(.top, 16)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("New subscription")
            .navigationBarTitleDisplayMode(.inline)
            .sheetCloseButton()
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { save() } label: {
                        Image(systemName: "checkmark")
                            .font(DS.Font.system(size: 16, weight: .semibold))
                            .foregroundStyle(canSave ? DS.Colors.textPrimary : DS.Colors.textDisabled)
                    }
                    .disabled(!canSave)
                    .accessibilityLabel("Save")
                }
            }
            .onAppear { nameFocused = true }
            .task(id: name) { await lookUpLogo() }
        }
    }

    private func save() {
        guard let money else { return }
        onSave(name.trimmingCharacters(in: .whitespaces), money, cadence, date, logoData)
        dismiss()
    }

    private func lookUpLogo() async {
        let query = name.trimmingCharacters(in: .whitespaces)
        guard query.count >= 2 else { logoData = nil; return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        isSearchingLogo = true
        let found = await logos.logo(forBrand: query)
        isSearchingLogo = false
        guard !Task.isCancelled else { return }
        logoData = found
    }


    private var avatar: some View {
        ZStack {
            if let logoData, let image = UIImage(data: logoData) {
                BrandLogoTile(image: image, side: 84, cornerRadius: DS.Radius.card)
            } else {
                Text(name.first.map { String($0).uppercased() } ?? "?")
                    .font(DS.Font.system(size: 34, weight: .semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .frame(width: 84, height: 84)
                    .background(Circle().fill(DS.Colors.textPrimary.opacity(0.06)))
            }
            if isSearchingLogo {
                ProgressView().controlSize(.small).tint(DS.Colors.textSecondary)
            }
        }
        .padding(.top, 4)
    }


    private var nameRow: some View {
        HStack {
            TextField(
                "",
                text: $name,
                prompt: Text("Name").foregroundStyle(DS.Colors.textSecondary)
            )
            .font(DS.Font.system(size: 17))
            .foregroundStyle(DS.Colors.textPrimary)
            .focused($nameFocused)
            .autocorrectionDisabled()
        }
        .padding(.horizontal, 20)
        .frame(height: 62)
    }

    private var amountRow: some View {
        HStack(spacing: 6) {
            Text(CurrencyCatalog.symbol(for: currency))
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textSecondary)
            TextField(
                "",
                text: $amount,
                prompt: Text("0.00").foregroundStyle(DS.Colors.textSecondary)
            )
            .font(DS.Font.system(size: 17))
            .foregroundStyle(DS.Colors.textPrimary)
            .keyboardType(.decimalPad)
        }
        .padding(.horizontal, 20)
        .frame(height: 62)
    }

    private var currencyRow: some View {
        HStack {
            Text("Currency")
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textSecondary)
            Spacer()
            Menu {
                ForEach(CurrencyCatalog.all) { entry in
                    Button {
                        currency = entry.currency
                    } label: {
                        Text(entry.symbol.isEmpty ? entry.code : "\(entry.code)  \(entry.symbol)")
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(currency.code)
                        .font(DS.Font.system(size: 17))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(DS.Font.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 62)
    }

    private var cadenceRow: some View {
        HStack {
            Text("Billing")
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textSecondary)
            Spacer()
            Menu {
                ForEach(Subscription.Cadence.allCases) { option in
                    Button(option.label) { cadence = option }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(cadence.label)
                        .font(DS.Font.system(size: 17))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(DS.Font.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 62)
    }

    private var dateRow: some View {
        HStack {
            Text("Next charge")
                .font(DS.Font.system(size: 17))
                .foregroundStyle(DS.Colors.textSecondary)
            Spacer()
            DatePicker("", selection: $date, displayedComponents: .date)
                .labelsHidden()
                .tint(DS.Colors.accent)
        }
        .padding(.horizontal, 20)
        .frame(height: 62)
    }

    private var separator: some View {
        DS.Colors.separator
            .frame(height: 1)
            .padding(.horizontal, 20)
    }
}
