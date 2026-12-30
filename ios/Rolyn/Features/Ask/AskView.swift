import PhotosUI
import SwiftUI

struct AskView: View {
    let deps: AppDependencies
    var listenOnOpen = false
    @State private var recorder = VoiceRecorder()
    @State private var transcribing = false
    @State private var offeringVoiceModel = false
    @State private var downloadingVoiceModel = false
    @State private var voiceError: String?
    @State private var screenshot: PhotosPickerItem?
    @State private var settings = AppSettings.shared
    @State private var model: OlynChatModel?
    @AppStorage(OlynClaudeConsent.automaticKey) private var claudeAutomatic = true
    @AppStorage(OlynClaudeConsent.consentKey) private var claudeConsent = false
    @State private var askingConsent = false
    @FocusState private var composerFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var scopeIdentity: String {
        "\(settings.selectedWorkspaceId?.uuidString ?? "default")/\(settings.selectedAccountId?.uuidString ?? "all")/\(settings.homeShowsAllAccounts)"
    }
    private var language: OlynLanguage { model?.language ?? .preferred }

    var body: some View {
        ZStack {
            DS.Colors.background.ignoresSafeArea()
            if let model {
                transcript(model)
                    .safeAreaInset(edge: .bottom, spacing: 0) { composer(model) }
            } else {
                ProgressView(language.text("Opening Olyn AI", "Открываю Olyn AI", "Otwieram Olyn AI", "Відкриваю Olyn AI"))
            }
        }
        .navigationTitle("Olyn AI")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let model {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(language.text("Clear chat", "Очистить чат", "Wyczyść czat", "Очистити чат"), systemImage: "trash") {
                            model.reset()
                        }
                            .disabled(model.busy || model.messages.isEmpty && model.draft.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(language.text("Chat options", "Параметры чата", "Opcje czatu", "Налаштування чату"))
                }
            }
        }
        .task {
            guard model == nil else { return }
            _ = try? await deps.activeScope(settings: settings)
            guard !Task.isCancelled else { return }
            var askClaude, askOnDevice: ((String) async throws -> OlynClaudeReply)?
            var resetClaude: () -> Void = {}
            var resetOnDevice: () -> Void = {}
            if #available(iOS 27.0, *) {
                let load: AssistantTools.Loader = { [deps, settings] history in
                    try await AssistantContext.load(deps: deps, settings: settings, history: history)
                }
                let save: AssistantTools.Saver = { [deps, settings] operation in
                    try await deps.recordOlynExpense(operation, id: UUID(), settings: settings, stillInScope: { true })
                }
                let assistant = ClaudeAssistant(engine: .claude, save: save, loadContext: load)
                let onDevice = ClaudeAssistant(engine: .onDevice, save: save, loadContext: load)
                askClaude = { try await assistant.answer($0) }
                resetClaude = { assistant.reset() }
                if Self.useOnDevice { askOnDevice = { try await onDevice.answer($0) } }
                resetOnDevice = { onDevice.reset() }
            }
            model = OlynChatModel(
                scopeIdentity: { scopeIdentity },
                loadContext: { history in
                    try await AssistantContext.load(deps: deps, settings: settings, history: history)
                },
                saveExpense: { expense, id, stillInScope in
                    try await deps.recordOlynExpense(expense, id: id, settings: settings, stillInScope: stillInScope)
                },
                askClaude: askClaude,
                resetClaude: resetClaude,
                claudeEnabled: claudeAutomatic,
                askOnDevice: askOnDevice,
                resetOnDevice: resetOnDevice,
                quota: ClaudeQuota()
            )
            if listenOnOpen, let model { toggleVoice(model) }
        }
        .onDisappear { if recorder.isRecording { recorder.cancel() } }
        .onChange(of: screenshot) { _, item in
            guard let item, let model else { return }
            screenshot = nil
            readScreenshot(item, model)
        }
        .onChange(of: claudeAutomatic) { _, value in model?.setClaudeEnabled(value) }
        .alert(language.text("Download the speech model?", "Скачать модель речи?",
                             "Pobrać model mowy?", "Завантажити модель мовлення?"),
               isPresented: $offeringVoiceModel) {
            Button(language.text("Download", "Скачать", "Pobierz", "Завантажити")) { downloadVoiceModel() }
            Button(language.text("Not now", "Не сейчас", "Nie teraz", "Не зараз"), role: .cancel) {}
        } message: {
            let voice = VoiceLanguageModels.selected.languageTitle
            Text(language.text(
                "Rolyn turns speech into text on this device. The model (\(voice)) is about 33 MB and is downloaded once from GitHub.",
                "Rolyn превращает речь в текст на этом устройстве. Модель (\(voice)) занимает около 33 МБ и скачивается один раз с GitHub.",
                "Rolyn zamienia mowę na tekst na tym urządzeniu. Model (\(voice)) ma około 33 MB i jest pobierany raz z GitHuba.",
                "Rolyn перетворює мовлення на текст на цьому пристрої. Модель (\(voice)) займає близько 33 МБ і завантажується один раз із GitHub."
            ))
        }
        .alert(language.text("Answer with Claude?", "Отвечать с помощью Claude?",
                             "Odpowiadać z pomocą Claude?", "Відповідати за допомогою Claude?"),
               isPresented: $askingConsent) {
            Button(language.text("Allow", "Разрешить", "Zezwól", "Дозволити")) {
                claudeConsent = true
                if let model { model.send() }
            }
            Button(language.text("On device only", "Только на устройстве", "Tylko na urządzeniu", "Лише на пристрої"), role: .cancel) {
                claudeAutomatic = false
                claudeConsent = true
                if let model { model.setClaudeEnabled(false); model.send() }
            }
        } message: {
            Text(language.text(
                "Your question and the Rolyn figures it needs (balances, spending, budgets, subscriptions, loan) are sent to Claude by Anthropic to write the answer. If the answer needs single operations, their date, amount, category, subcategory, merchant and comment are sent too. Anthropic does not use them to train models. You can switch to on-device answers under the chat at any time.",
                "Твой вопрос и нужные для ответа цифры Rolyn (балансы, траты, бюджеты, подписки, кредит) отправляются в Claude от Anthropic. Если для ответа нужны отдельные операции, отправляются и их дата, сумма, категория, подкатегория, магазин и комментарий. Anthropic не обучает на них модели. Под чатом можно в любой момент переключиться на ответы на устройстве.",
                "Twoje pytanie i potrzebne dane Rolyn (salda, wydatki, budżety, subskrypcje, kredyt) są wysyłane do Claude firmy Anthropic. Jeśli odpowiedź wymaga pojedynczych operacji, wysyłane są też ich data, kwota, kategoria, podkategoria, sklep i komentarz. Anthropic nie trenuje na nich modeli. Pod czatem możesz w każdej chwili przełączyć się na odpowiedzi na urządzeniu.",
                "Твоє запитання й потрібні цифри Rolyn (баланси, витрати, бюджети, підписки, кредит) надсилаються до Claude від Anthropic. Якщо для відповіді потрібні окремі операції, надсилаються також їхні дата, сума, категорія, підкатегорія, магазин і коментар. Anthropic не навчає на них моделі. Під чатом можна будь-коли перейти на відповіді на пристрої."
            ))
        }
        .onChange(of: scopeIdentity) { _, _ in model?.reset() }
        .onDisappear { model?.reset() }
    }

    private func toggleVoice(_ model: OlynChatModel) {
        voiceError = nil
        if recorder.isRecording {
            let url: URL
            do { url = try recorder.stop() } catch { voiceError = error.localizedDescription; return }
            transcribing = true
            Task {
                defer { transcribing = false }
                do {
                    let language = VoiceLanguageModels.selected
                    let transcript = try await AppleVoiceTranscriber()
                        .transcribe(audioURL: url, language: language, contextualStrings: ["зп", "zł", "PLN", "Rolyn", "Olyn"])
                    let text = SpokenAmount.normalized(transcript.text)
                    try? FileManager.default.removeItem(at: url)
                    guard !text.isEmpty else { return }
                    model.draft = text
                    if transcript.engine != .tinyASR { submit(model, claudeAllowed: FreeTier.isUnlimited(.voice)) }
                } catch {
                    voiceError = model.language.text("Could not recognize speech. Try again.", "Не удалось распознать речь. Попробуй ещё раз.",
                                                     "Nie udało się rozpoznać mowy. Spróbuj ponownie.", "Не вдалося розпізнати мову. Спробуй ще раз.")
                }
            }
        } else if VoiceLanguageModels.modelToDownload != nil {
            offeringVoiceModel = true
        } else {
            composerFocused = false
            Task {
                do { try await recorder.start() } catch {
                    voiceError = model.language.text("Allow the microphone in Settings to talk to Olyn.", "Разреши доступ к микрофону в Настройках, чтобы говорить с Olyn.",
                                                     "Zezwól na mikrofon w Ustawieniach, aby mówić do Olyn.", "Дозволь мікрофон у Налаштуваннях, щоб говорити з Olyn.")
                }
            }
        }
    }

    private func downloadVoiceModel() {
        guard let voiceModel = VoiceLanguageModels.modelToDownload else { return }
        voiceError = nil
        transcribing = true
        downloadingVoiceModel = true
        Task {
            defer { transcribing = false; downloadingVoiceModel = false }
            do { try await voiceModel.install() } catch {
                voiceError = language.text("Download failed. Check the connection and try again.",
                                           "Не удалось скачать. Проверь интернет и попробуй ещё раз.",
                                           "Pobieranie nie powiodło się. Sprawdź połączenie i spróbuj ponownie.",
                                           "Не вдалося завантажити. Перевір інтернет і спробуй ще раз.")
            }
        }
    }

    private func readScreenshot(_ item: PhotosPickerItem, _ model: OlynChatModel) {
        voiceError = nil
        transcribing = true
        Task {
            defer { transcribing = false }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw VisionReceiptScanner.Failure.noText }
                model.draft = try await OlynScreenshot.read(data)
                submit(model)
            } catch {
                voiceError = model.language.text("Could not read text on this image.", "Не удалось прочитать текст на картинке.",
                                                 "Nie udało się odczytać tekstu z obrazu.", "Не вдалося прочитати текст на зображенні.")
            }
        }
    }

    private func submit(_ model: OlynChatModel, claudeAllowed: Bool = true) {
        if claudeAllowed, model.claudeEnabled, !claudeConsent, model.pendingExpense == nil {
            askingConsent = true
        } else {
            model.send(claudeAllowed: claudeAllowed)
        }
    }

    private func transcript(_ model: OlynChatModel) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if model.messages.isEmpty { chatStart(model) }
                    ForEach(model.messages) { message in
                        switch message.content {
                        case let .user(text): userMessage(text, language: message.language)
                        case let .reply(text): responseText(text)
                        case let .analysis(analysis): OlynAnalysisCard(analysis: analysis)
                        case let .claudeInsight(text): responseText(text, by: "Claude")
                        case let .deviceInsight(text): responseText(text, by: "Apple Intelligence")
                        case let .chart(chart): OlynChartCard(chart: chart)
                        case let .saved(receipt): expenseCard(receipt, language: message.language)
                        }
                    }
                    if model.busy && model.route != .waiting {
                        HStack(spacing: 8) {
                            ProgressView().accessibilityHidden(true)
                            Text(model.language.text("Checking Rolyn…", "Проверяю данные Rolyn…", "Sprawdzam dane Rolyn…", "Перевіряю дані Rolyn…"))
                                .font(.callout)
                        }
                        .foregroundStyle(DS.Colors.textSecondary)
                    }
                    if let error = model.errorText {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.callout)
                            .foregroundStyle(DS.Colors.spent)
                            .accessibilityIdentifier("olyn.error")
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 22)
                .padding(.bottom, 10)
            }
            .defaultScrollAnchor(model.messages.isEmpty ? .top : .bottom, for: .alignment)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.messages.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: model.errorText) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private static let coffeePrice = ["PLN": "15", "UAH": "80", "RUB": "300", "JPY": "500", "KRW": "5000"]

    private func chatStart(_ model: OlynChatModel) -> some View {
        let balance = model.language.text("What’s my balance?", "Какой у меня баланс?",
                                          "Jakie mam saldo?", "Який у мене баланс?")
        let amount = Self.coffeePrice[settings.mainCurrency.code] ?? "5"
        let expense = model.language.text("\(amount) coffee", "\(amount) кофе", "\(amount) kawa", "\(amount) кава")
        return VStack(alignment: .leading, spacing: 14) {
            Text(model.language.text("Your finances in Rolyn", "Твои финансы в Rolyn",
                                     "Twoje finanse w Rolyn", "Твої фінанси в Rolyn"))
                .font(.title2.weight(.semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                starter(model.language.analysisExample, icon: "chart.bar.xaxis", identifier: "olyn.starter.analysis") {
                    composerFocused = false
                    model.draft = model.language.analysisExample
                    submit(model)
                }
                Divider()
                starter(balance, icon: "wallet.bifold", identifier: "olyn.starter.balance") {
                    composerFocused = false
                    model.draft = balance
                    submit(model)
                }
                Divider()
                starter(expense, icon: "plus.circle", identifier: "olyn.starter.expense") {
                    model.draft = expense
                    composerFocused = true
                }
            }
            .padding(.horizontal, 13)
            .background(DS.Colors.card, in: RoundedRectangle(cornerRadius: DS.Radius.field))
            .disabled(model.busy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 12)
    }

    private func starter(
        _ title: String, icon: String, identifier: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                Text(title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(DS.Colors.textPrimary)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func userMessage(_ text: String, language: OlynLanguage) -> some View {
        HStack {
            Spacer(minLength: 26)
            Text(Self.formatted(text))
                .font(.body)
                .lineSpacing(2)
                .foregroundStyle(DS.Colors.textPrimary)
                .padding(.horizontal, 15)
                .padding(.vertical, 11)
                .background(DS.Colors.leafSoft, in: RoundedRectangle(cornerRadius: DS.Radius.field))
                .textSelection(.enabled)
                .accessibilityLabel(language.text("You", "Ты", "Ty", "Ти") + ". " + text)
        }
    }

    @available(iOS 27.0, *)
    private static var useOnDevice: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-testing"), !UserDefaults.standard.bool(forKey: "olynOnDeviceInTests") { return false }
        return ClaudeAssistant.onDeviceAvailable
    }

    static func formatted(_ text: String) -> AttributedString {
        let lines = text.components(separatedBy: "\n").map { line -> String in
            line.hasPrefix("- ") ? "•  " + line.dropFirst(2) : line
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: lines.joined(separator: "\n"), options: options))
            ?? AttributedString(text)
    }

    private func responseText(_ text: String, by author: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let author {
                Label(author, systemImage: "text.bubble")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.Colors.accent)
            }
            Text(Self.formatted(text))
                .font(.body)
                .lineSpacing(2)
                .foregroundStyle(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("olyn.reply")
        }
        .padding(13)
        .background(DS.Colors.card, in: RoundedRectangle(cornerRadius: DS.Radius.field))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func expenseCard(_ receipt: OlynExpenseReceipt, language: OlynLanguage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                CategoryAvatar(imageData: nil, icon: receipt.categoryIcon, colorHex: receipt.categoryColor,
                               size: 42)
                    .accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        receiptIdentity(receipt).fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        receiptAmount(receipt).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        receiptIdentity(receipt)
                        receiptAmount(receipt)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Label(receipt.isIncome
                  ? language.text("Income saved", "Доход записан", "Przychód zapisany", "Дохід записано")
                  : language.text("Expense saved", "Расход записан", "Wydatek zapisany", "Витрату записано"),
                  systemImage: "checkmark.circle")
                .font(.caption.weight(.medium))
                .foregroundStyle(DS.Colors.accent)
                .accessibilityIdentifier("olyn.expense.saved")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(DS.Colors.card, in: RoundedRectangle(cornerRadius: DS.Radius.field))
    }

    private func receiptIdentity(_ receipt: OlynExpenseReceipt) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: receipt.title)
                .font(.body.weight(.semibold))
                .foregroundStyle(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: [receipt.accountName, receipt.categoryName].compactMap { $0 }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func receiptAmount(_ receipt: OlynExpenseReceipt) -> some View {
        Text((receipt.isIncome ? "+" : "") + Formatters.money(
            minor: receipt.isIncome ? receipt.money.amountMinor : receipt.money.negated.amountMinor, currency: receipt.money.currency))
            .font(.body.weight(.semibold))
            .foregroundStyle(receipt.isIncome ? DS.Colors.green : DS.Colors.spent)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityIdentifier("olyn.expense.amount")
    }

    private func micButton(_ model: OlynChatModel) -> some View {
        Button { toggleVoice(model) } label: {
            Group {
                if transcribing { ProgressView().tint(DS.Colors.onForest) }
                else { Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill").font(.headline) }
            }
            .foregroundStyle(recorder.isRecording ? Color.white : DS.Colors.onForest)
            .frame(width: 44, height: 44)
            .background(recorder.isRecording ? DS.Colors.spent : DS.Colors.forest, in: Circle())
            .symbolEffect(.pulse, isActive: recorder.isRecording)
        }
        .buttonStyle(SendButtonStyle())
        .disabled(transcribing || model.busy && model.route != .waiting)
        .accessibilityLabel(recorder.isRecording
            ? VoiceLanguageModels.usesTinyASR
                ? model.language.text("Stop", "Остановить", "Zatrzymaj", "Зупинити")
                : model.language.text("Stop and send", "Остановить и отправить", "Zatrzymaj i wyślij", "Зупинити й надіслати")
            : model.language.text("Speak to Olyn", "Сказать голосом", "Powiedz głosem", "Сказати голосом"))
        .accessibilityIdentifier("olyn.mic")
        .padding(4)
    }

    private func voiceStatus(_ language: OlynLanguage) -> String {
        if downloadingVoiceModel {
            return language.text("Downloading the speech model…", "Скачиваю модель речи…",
                                 "Pobieram model mowy…", "Завантажую модель мовлення…")
        }
        if transcribing { return language.text("Recognizing…", "Распознаю…", "Rozpoznaję…", "Розпізнаю…") }
        if VoiceLanguageModels.usesTinyASR {
            return language.text("Listening… Tap ■, then check the text", "Слушаю… Нажми ■ и проверь текст",
                                 "Słucham… Stuknij ■ i sprawdź tekst", "Слухаю… Натисни ■ і перевір текст")
        }
        return language.text("Listening… Tap ■ to send", "Слушаю… Нажми ■, чтобы отправить",
                             "Słucham… Stuknij ■, aby wysłać", "Слухаю… Натисни ■, щоб надіслати")
    }

    private func answerMode(_ model: OlynChatModel) -> some View {
        let language = model.language
        let status: (String, String) = switch model.route {
        case _ where model.route != .waiting && model.claudeLimitReached:
            (language.text("Claude limit for today · On-device AI", "Лимит Claude на сегодня · ИИ на устройстве",
                           "Limit Claude na dziś · AI na urządzeniu", "Ліміт Claude на сьогодні · ШІ на пристрої"), "hourglass")
        case .idle where model.claudeEnabled:
            (language.text("Claude · Auto", "Claude · Авто", "Claude · Auto", "Claude · Авто") + model.remainingSuffix, "bolt")
        case .waiting:
            (language.text("Thinking…", "Думаю…", "Myślę…", "Думаю…"), "ellipsis")
        case .claude:
            (language.text("With Claude", "С участием Claude", "Z pomocą Claude", "За участю Claude") + model.remainingSuffix, "checkmark.circle")
        case .onDevice:
            (language.text("On-device AI", "ИИ на устройстве", "AI na urządzeniu", "ШІ на пристрої"), "cpu")
        case .checked:
            (language.text("Claude · No extra insight", "Claude · Без дополнений", "Claude · Bez dodatkowych wniosków", "Claude · Без доповнень"), "checkmark.circle")
        case .unavailable:
            (language.text("Claude unavailable · Rolyn reply", "Claude недоступен · Ответ Rolyn",
                           "Claude niedostępny · Odpowiedź Rolyn", "Claude недоступний · Відповідь Rolyn"), "exclamationmark.circle")
        case .idle, .local:
            (language.text("On device", "На устройстве", "Na urządzeniu", "На пристрої"), "iphone")
        }
        return Menu {
            Section {
                Picker(language.text("Answer mode", "Режим ответа", "Tryb odpowiedzi", "Режим відповіді"), selection: $claudeAutomatic) {
                    Text(language.text("Claude automatically", "Claude автоматически",
                                       "Claude automatycznie", "Claude автоматично")).tag(true)
                    Text(language.text("On device only", "Только на устройстве",
                                       "Tylko na urządzeniu", "Лише на пристрої")).tag(false)
                }
            } footer: {
                Text(language.text(
                    "Claude reads your question and the Rolyn figures it needs. Expenses you type are saved by Rolyn on device.",
                    "Claude читает твой вопрос и нужные цифры Rolyn. Расходы, которые ты вводишь, Rolyn сохраняет на устройстве.",
                    "Claude czyta pytanie i potrzebne dane Rolyn. Wpisane wydatki Rolyn zapisuje na urządzeniu.",
                    "Claude читає запитання й потрібні цифри Rolyn. Витрати, які ти вводиш, Rolyn зберігає на пристрої."
                ))
            }
            if model.route != .claude, let failure = model.claudeFailure {
                Section(language.text("Error", "Ошибка", "Błąd", "Помилка")) {
                    Button(failure) { UIPasteboard.general.string = failure }
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: status.1).accessibilityHidden(true)
                Text(status.0)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(DS.Colors.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("olyn.answer-mode")
    }

    private func composer(_ model: OlynChatModel) -> some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 6) {
            if recorder.isRecording || transcribing {
                Text(voiceStatus(model.language))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.Colors.accent)
            } else if let voiceError {
                Text(voiceError).font(.caption).foregroundStyle(DS.Colors.spent)
            } else if model.draft.count > OlynChatModel.inputLimit {
                Text(model.language.text(
                    "Use 500 characters or fewer.", "Сократи сообщение до 500 символов.",
                    "Użyj maksymalnie 500 znaków.", "Скороти повідомлення до 500 символів."
                ))
                    .font(.caption)
                    .foregroundStyle(DS.Colors.spent)
            } else if model.pendingExpenses.count > 1 {
                Text(model.language.text("Save \(model.pendingExpenses.count) operations",
                                         "Записать операций: \(model.pendingExpenses.count)",
                                         "Zapisz operacje: \(model.pendingExpenses.count)",
                                         "Записати операцій: \(model.pendingExpenses.count)"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.Colors.accent)
            } else if let expense = model.pendingExpense {
                Text((expense.isIncome
                      ? model.language.text("Save income", "Записать доход", "Zapisz przychód", "Записати дохід")
                      : model.pendingExpense?.isIncome == true
                        ? model.language.text("Save income", "Записать доход", "Zapisz przychód", "Записати дохід")
                        : model.language.text("Save expense", "Сохранить расход", "Zapisz wydatek", "Зберегти витрату"))
                     + " · " + (expense.currencyGiven ? OlynAnalysis.format(expense.money)
                                : NSDecimalNumber(decimal: expense.money.decimalValue).stringValue))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DS.Colors.accent)
            }
            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $screenshot, matching: .screenshots) {
                    Image(systemName: "photo.badge.plus")
                        .font(.headline)
                        .foregroundStyle(DS.Colors.accent)
                        .frame(width: 44, height: 44)
                }
                .disabled(transcribing || recorder.isRecording)
                .accessibilityLabel(model.language.text("Add from screenshot", "Добавить со скриншота",
                                                        "Dodaj ze zrzutu ekranu", "Додати зі скриншота"))
                .accessibilityIdentifier("olyn.screenshot")
                .padding(.leading, 4).padding(.bottom, 4)
                let inputLabel = model.language.text("Message Olyn", "Напиши Olyn", "Napisz do Olyn", "Напиши Olyn")
                let placeholder = dynamicTypeSize.isAccessibilitySize
                    ? model.language.text("Message", "Напиши", "Napisz", "Напиши")
                    : inputLabel
                TextField(inputLabel, text: $model.draft,
                          prompt: Text(placeholder)
                            .foregroundColor(DS.Colors.textSecondary),
                          axis: .vertical)
                    .font(.body)
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1...4)
                    .padding(.vertical, 11)
                    .padding(.leading, 14)
                    .frame(minHeight: 48)
                    .focused($composerFocused)
                    .accessibilityLabel(inputLabel)
                    .accessibilityIdentifier("olyn.input")

                if model.draft.isEmpty || recorder.isRecording {
                    micButton(model)
                } else {
                Button {
                    composerFocused = false
                    submit(model)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.headline)
                        .foregroundStyle(model.canSend ? DS.Colors.onForest : DS.Colors.textSecondary)
                        .frame(width: 44, height: 44)
                        .background(model.canSend ? DS.Colors.forest : DS.Colors.pill, in: Circle())
                }
                .buttonStyle(SendButtonStyle())
                .disabled(!model.canSend)
                .accessibilityLabel(model.pendingExpense == nil
                    ? model.language.text("Send message", "Отправить сообщение", "Wyślij wiadomość", "Надіслати повідомлення")
                    : model.pendingExpense?.isIncome == true
                        ? model.language.text("Save income", "Записать доход", "Zapisz przychód", "Записати дохід")
                        : model.language.text("Save expense", "Сохранить расход", "Zapisz wydatek", "Зберегти витрату"))
                .accessibilityIdentifier("olyn.send")
                .padding(4)
                }
            }
            .background(DS.Colors.cardElevated, in: RoundedRectangle(cornerRadius: DS.Radius.field))
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.field)
                    .strokeBorder(composerFocused ? DS.Colors.accent : DS.Colors.hairline, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            if model.hasClaude { answerMode(model) }
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DS.Spacing.margin)
        .padding(.vertical, 9)
        .background(DS.Colors.background)
        .tint(DS.Colors.accent)
    }
}

private struct SendButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.76 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
