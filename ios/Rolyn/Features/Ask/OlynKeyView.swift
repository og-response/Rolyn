import SwiftUI

struct OlynKeyView: View {
    let language: OlynLanguage
    let onConnect: (OlynConnection) -> Void
    @State private var form: OlynKeyForm
    @State private var choosing = false
    @FocusState private var focused: Field?

    private enum Field { case address, key }

    init(language: OlynLanguage, connection: OlynConnection?, onConnect: @escaping (OlynConnection) -> Void) {
        self.language = language
        self.onConnect = onConnect
        _form = State(initialValue: OlynKeyForm(connection, store: .current))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.l) {
                VStack(spacing: 0) {
                    serviceRow
                    if form.provider == .custom {
                        RowSeparator(leadingInset: DS.Spacing.m)
                        addressRow
                    }
                    RowSeparator(leadingInset: DS.Spacing.m)
                    keyRow
                    if !form.models.isEmpty {
                        RowSeparator(leadingInset: DS.Spacing.m)
                        modelRow
                    }
                }
                .dsSurfaceCard(cornerRadius: DS.Radius.card)
                VStack(alignment: .leading, spacing: DS.Spacing.m) {
                    if let error = form.error {
                        Text(error.text(form.name, language))
                            .foregroundStyle(DS.Colors.spent)
                            .accessibilityIdentifier("olyn.key.error")
                    }
                    if let page = form.provider.keyPage {
                        Link(language.text("Get a key from \(form.provider.name)", "Получить ключ в \(form.provider.name)",
                                           "Pobierz klucz w \(form.provider.name)", "Отримати ключ у \(form.provider.name)"),
                             destination: page)
                            .font(DS.Font.role(.label))
                            .tint(DS.Colors.accent)
                    }
                    Text(disclosure).foregroundStyle(DS.Colors.textSecondary)
                }
                .font(DS.Font.role(.caption))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, DS.Spacing.s)
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.vertical, DS.Spacing.m)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DS.Colors.background)
        .safeAreaInset(edge: .bottom) { action }
        .navigationTitle(language.text("Your own key", "Свой ключ", "Własny klucz", "Свій ключ"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $choosing) {
            OlynModelList(language: language, models: form.models, chosen: form.model) {
                form.model = $0
                choosing = false
            }
        }
        .sensoryFeedback(.success, trigger: form.models.isEmpty) { _, isEmpty in !isEmpty }
    }

    private var serviceRow: some View {
        HStack {
            label(language.text("Service", "Сервис", "Usługa", "Сервіс"))
            Spacer()
            Picker("", selection: $form.provider) {
                ForEach(OlynConnection.Provider.allCases) { provider in
                    Text(provider == .custom ? language.text("Own server", "Свой сервер", "Własny serwer", "Свій сервер") : provider.name)
                        .tag(provider)
                }
            }
            .labelsHidden()
            .tint(DS.Colors.accent)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .accessibilityLabel(language.text("Service", "Сервис", "Usługa", "Сервіс"))
            .accessibilityIdentifier("olyn.key.service")
        }
        .padding(.leading, DS.Spacing.m)
        .padding(.trailing, DS.Spacing.xs)
        .frame(minHeight: DS.Size.primaryButton)
    }

    private var addressRow: some View {
        HStack(spacing: DS.Spacing.m) {
            label(language.text("Address", "Адрес", "Adres", "Адреса"))
            TextField("192.168.0.10:11434", text: $form.address)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .font(DS.Font.role(.body))
                .focused($focused, equals: .address)
                .submitLabel(.next)
                .onSubmit { focused = .key }
                .accessibilityIdentifier("olyn.key.address")
        }
        .padding(.horizontal, DS.Spacing.m)
        .frame(minHeight: DS.Size.primaryButton)
    }

    private var keyRow: some View {
        HStack(spacing: DS.Spacing.m) {
            label(language.text("Key", "Ключ", "Klucz", "Ключ"))
            SecureField(form.provider.needsKey ? language.text("Paste it here", "Вставь его сюда", "Wklej go tutaj", "Встав його сюди")
                            : language.text("If it has one", "Если он есть", "Jeśli jest", "Якщо він є"), text: $form.key)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .font(DS.Font.role(.body))
                .focused($focused, equals: .key)
                .submitLabel(.go)
                .onSubmit(check)
                .accessibilityIdentifier("olyn.key.key")
            PasteButton(payloadType: String.self) { values in
                guard let value = values.first else { return }
                Task { @MainActor in form.key = value.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.capsule)
            .tint(DS.Colors.accent)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .padding(.leading, DS.Spacing.m)
        .padding(.trailing, DS.Spacing.s)
        .frame(minHeight: DS.Size.primaryButton)
    }

    private var modelRow: some View {
        Button { focused = nil; choosing = true } label: {
            HStack(spacing: DS.Spacing.s) {
                label(language.text("Model", "Модель", "Model", "Модель"))
                Spacer()
                Text(form.modelTitle ?? language.text("Choose", "Выбери", "Wybierz", "Вибери"))
                    .font(DS.Font.role(.body))
                    .foregroundStyle(form.modelTitle == nil ? DS.Colors.accent : DS.Colors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.right")
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DS.Spacing.m)
            .frame(minHeight: DS.Size.primaryButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsRow)
        .accessibilityIdentifier("olyn.key.model")
    }

    private var action: some View {
        Button {
            if form.models.isEmpty { check() }
            else if form.model == nil { choosing = true }
            else if let connection = form.connect() { onConnect(connection) }
        } label: {
            if form.checking {
                ProgressView().tint(DS.Colors.onForest)
            } else {
                Text(form.models.isEmpty
                     ? language.text("Check key", "Проверить ключ", "Sprawdź klucz", "Перевірити ключ")
                     : form.model == nil
                       ? language.text("Choose a model", "Выбрать модель", "Wybierz model", "Вибрати модель")
                       : language.text("Allow and connect", "Разрешить и подключить", "Zezwól i połącz", "Дозволити й підключити"))
            }
        }
        .buttonStyle(.dsPrimary)
        .disabled(form.models.isEmpty && !form.canCheck)
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.vertical, DS.Spacing.s)
        .background(DS.Colors.background)
        .accessibilityIdentifier("olyn.key.action")
    }

    private var disclosure: String {
        let name = form.name
        let sent = language.text(
            "For each answer \(name) receives your question, this chat and the figures it needs: balances, income, spending, budgets, subscriptions, the loan and, when asked, single operations with their shop and comment. Without Apple Intelligence it also receives the bank messages you log through Shortcuts.",
            "Для каждого ответа \(name) получает твой вопрос, этот чат и нужные цифры: балансы, доходы, траты, бюджеты, подписки, кредит и, если спросишь, отдельные операции с магазином и комментарием. Без Apple Intelligence он получает и сообщения банка, которые ты записываешь через «Команды».",
            "Do każdej odpowiedzi \(name) otrzymuje Twoje pytanie, ten czat i potrzebne dane: salda, przychody, wydatki, budżety, subskrypcje, kredyt i, gdy o to zapytasz, pojedyncze operacje ze sklepem i komentarzem. Bez Apple Intelligence otrzymuje też wiadomości z banku, które zapisujesz przez Skróty.",
            "Для кожної відповіді \(name) отримує твоє запитання, цей чат і потрібні цифри: баланси, доходи, витрати, бюджети, підписки, кредит і, якщо спитаєш, окремі операції з магазином і коментарем. Без Apple Intelligence він отримує й повідомлення банку, які ти записуєш через «Команди»."
        )
        let price = language.text(
            "\(name) bills your account by its own prices.",
            "\(name) списывает плату с твоего счёта по своим ценам.",
            "\(name) obciąża Twoje konto według swoich cen.",
            "\(name) списує плату з твого рахунку за своїми цінами."
        )
        let storage = language.text(
            "The key stays in the Keychain of this device. It is not in iCloud or in backups.",
            "Ключ хранится в связке ключей этого устройства. Его нет в iCloud и в резервных копиях.",
            "Klucz zostaje w pęku kluczy tego urządzenia. Nie ma go w iCloud ani w kopiach zapasowych.",
            "Ключ зберігається у в’язці ключів цього пристрою. Його немає в iCloud і в резервних копіях."
        )
        return (form.provider.needsKey ? [sent, price, storage] : [sent, storage]).joined(separator: " ")
    }

    private func label(_ title: String) -> some View {
        Text(title)
            .font(DS.Font.role(.body))
            .foregroundStyle(DS.Colors.textPrimary)
            .fixedSize()
    }

    private func check() {
        guard form.canCheck else { return }
        focused = nil
        Task {
            await form.check()
            if !form.models.isEmpty, form.model == nil { choosing = true }
        }
    }
}

private struct OlynModelList: View {
    let language: OlynLanguage
    let models: [OlynModelCatalog.Item]
    let chosen: String?
    let onChoose: (String) -> Void
    @State private var search = ""

    private var found: [OlynModelCatalog.Item] {
        search.isEmpty ? models : models.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List(found) { item in
            Button { onChoose(item.id) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                        Text(item.title)
                            .font(DS.Font.role(.body))
                            .foregroundStyle(DS.Colors.textPrimary)
                        if item.title != item.id {
                            Text(item.id)
                                .font(DS.Font.role(.caption))
                                .foregroundStyle(DS.Colors.textSecondary)
                        }
                    }
                    Spacer()
                    if item.id == chosen {
                        Image(systemName: "checkmark")
                            .font(DS.Font.role(.label))
                            .foregroundStyle(DS.Colors.accent)
                    }
                }
                .contentShape(Rectangle())
            }
            .listRowBackground(DS.Colors.card)
            .accessibilityAddTraits(item.id == chosen ? .isSelected : [])
        }
        .scrollContentBackground(.hidden)
        .background(DS.Colors.background)
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
        .overlay { if found.isEmpty { ContentUnavailableView.search(text: search) } }
        .navigationTitle(language.text("Model", "Модель", "Model", "Модель"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
