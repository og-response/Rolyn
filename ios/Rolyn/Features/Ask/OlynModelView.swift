import SwiftUI

struct OlynModelView: View {
    let language: OlynLanguage
    @AppStorage(OlynConnectionStore.usesOwnKey) private var usesOwnKey = false
    @State private var connection = OlynConnectionStore.current.connection()
    @State private var readiness = BankNotificationReadiness.current
    @State private var connecting = false
    @State private var confirmsRemoval = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.l) {
                    VStack(spacing: 0) {
                        deviceRow
                        RowSeparator(leadingInset: OlynModelStyle.separatorInset)
                        ownKeyRow
                    }
                    .dsSurfaceCard(cornerRadius: DS.Radius.card)
                    if connection != nil {
                        VStack(spacing: 0) {
                            manageRow(language.text("Change service, model or key", "Сменить сервис, модель или ключ",
                                                    "Zmień usługę, model lub klucz", "Змінити сервіс, модель або ключ"),
                                      icon: "slider.horizontal.3", color: DS.Colors.textPrimary) { connecting = true }
                                .accessibilityIdentifier("olyn.model.change")
                            RowSeparator(leadingInset: OlynModelStyle.separatorInset)
                            manageRow(language.text("Remove key", "Удалить ключ", "Usuń klucz", "Видалити ключ"),
                                      icon: "trash", color: DS.Colors.spent) { confirmsRemoval = true }
                                .accessibilityIdentifier("olyn.model.remove")
                        }
                        .dsSurfaceCard(cornerRadius: DS.Radius.card)
                    }
                    Text(language.text(
                        "If your service does not answer, Olyn replies on the device. An operation you type, such as “15 coffee”, never leaves it.",
                        "Если твой сервис не ответит, Olyn ответит на устройстве. Операция, которую ты вводишь сам, например «15 кофе», никуда не отправляется.",
                        "Jeśli Twoja usługa nie odpowie, Olyn odpowie na urządzeniu. Operacja, którą wpisujesz, np. „15 kawa”, nigdzie nie jest wysyłana.",
                        "Якщо твій сервіс не відповість, Olyn відповість на пристрої. Операція, яку ти вводиш сам, наприклад «15 кава», нікуди не надсилається."
                    ))
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, DS.Spacing.s)
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.vertical, DS.Spacing.m)
            }
            .background(DS.Colors.background)
            .navigationTitle(language.text("Answer model", "Модель ответов", "Model odpowiedzi", "Модель відповідей"))
            .navigationBarTitleDisplayMode(.inline)
            .sheetCloseButton()
            .navigationDestination(isPresented: $connecting) {
                OlynKeyView(language: language, connection: connection) {
                    connection = $0
                    connecting = false
                }
            }
            .confirmationDialog(
                language.text("Remove the key from this device?", "Удалить ключ с этого устройства?",
                              "Usunąć klucz z tego urządzenia?", "Видалити ключ із цього пристрою?"),
                isPresented: $confirmsRemoval, titleVisibility: .visible
            ) {
                Button(language.text("Remove key", "Удалить ключ", "Usuń klucz", "Видалити ключ"), role: .destructive) {
                    OlynConnectionStore.current.remove()
                    connection = nil
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { readiness = .current }
            }
        }
    }

    private var deviceRow: some View {
        choice(
            language.text("On this device", "На устройстве", "Na urządzeniu", "На пристрої"),
            detail: deviceDetail, icon: "iphone", tint: DS.Colors.Icon.blue, isChosen: !usesOwnKey || connection == nil
        ) { if connection != nil { usesOwnKey = false } }
            .accessibilityIdentifier("olyn.model.device")
    }

    private var deviceDetail: String {
        switch readiness {
        case .ready:
            language.text("Apple Intelligence. Free, and nothing leaves the device.",
                          "Apple Intelligence. Бесплатно, и ничего не уходит с устройства.",
                          "Apple Intelligence. Za darmo i nic nie opuszcza urządzenia.",
                          "Apple Intelligence. Безкоштовно, і нічого не залишає пристрій.")
        case .turnOnAppleIntelligence:
            language.text("Apple Intelligence is off. Turn it on in Settings for better answers.",
                          "Apple Intelligence выключен. Включи его в Настройках, и ответы станут лучше.",
                          "Apple Intelligence jest wyłączone. Włącz je w Ustawieniach, a odpowiedzi będą lepsze.",
                          "Apple Intelligence вимкнено. Увімкни його в Налаштуваннях, і відповіді стануть кращими.")
        case .preparing:
            language.text("Apple Intelligence is still downloading. Until then Rolyn gives short answers.",
                          "Apple Intelligence ещё загружается. Пока Rolyn отвечает коротко.",
                          "Apple Intelligence jeszcze się pobiera. Do tego czasu Rolyn odpowiada krótko.",
                          "Apple Intelligence ще завантажується. Поки що Rolyn відповідає коротко.")
        case .unsupportedDevice, .needsNewerSystem:
            language.text("This device has no Apple Intelligence, so Rolyn gives short answers.",
                          "На этом устройстве нет Apple Intelligence, поэтому Rolyn отвечает коротко.",
                          "To urządzenie nie ma Apple Intelligence, więc Rolyn odpowiada krótko.",
                          "На цьому пристрої немає Apple Intelligence, тому Rolyn відповідає коротко.")
        }
    }

    private var ownKeyRow: some View {
        choice(
            connection.map { $0.name + " · " + language.text("your key", "твой ключ", "Twój klucz", "твій ключ") }
                ?? language.text("Your own key", "Свой ключ", "Własny klucz", "Свій ключ"),
            detail: connection?.model ?? language.text(
                "Claude, OpenAI, Gemini, OpenRouter or your own server. The service bills you.",
                "Claude, OpenAI, Gemini, OpenRouter или свой сервер. Платишь сервису напрямую.",
                "Claude, OpenAI, Gemini, OpenRouter lub własny serwer. Płacisz bezpośrednio usłudze.",
                "Claude, OpenAI, Gemini, OpenRouter або свій сервер. Платиш сервісу напряму."),
            icon: "key.fill", tint: DS.Colors.Icon.orange, isChosen: connection != nil && usesOwnKey,
            opens: connection == nil
        ) { if connection == nil { connecting = true } else { usesOwnKey = true } }
            .accessibilityIdentifier("olyn.model.own")
    }

    private func choice(
        _ title: String, detail: String, icon: String, tint: Color, isChosen: Bool, opens: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: DS.Spacing.m) {
                OlynModelStyle.tile(icon, tint)
                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    Text(title)
                        .font(DS.Font.role(.headline))
                        .foregroundStyle(DS.Colors.textPrimary)
                    Text(detail)
                        .font(DS.Font.role(.caption))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: opens ? "chevron.right" : "checkmark")
                    .font(DS.Font.role(.label))
                    .foregroundStyle(opens ? DS.Colors.textTertiary : DS.Colors.accent)
                    .opacity(opens || isChosen ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(DS.Spacing.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsRow)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func manageRow(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: DS.Spacing.m) {
                Image(systemName: icon)
                    .font(DS.Font.role(.headline))
                    .frame(width: DS.Size.childIcon)
                    .accessibilityHidden(true)
                Text(title).font(DS.Font.role(.body))
                Spacer(minLength: 0)
            }
            .foregroundStyle(color)
            .padding(.horizontal, DS.Spacing.m)
            .frame(minHeight: DS.Size.primaryButton)
            .contentShape(Rectangle())
        }
        .buttonStyle(.dsRow)
    }
}

@MainActor
enum OlynModelStyle {
    static var separatorInset: CGFloat { DS.Spacing.m * 2 + DS.Size.childIcon }

    static func tile(_ icon: String, _ tint: Color) -> some View {
        Image(systemName: icon)
            .font(DS.Font.role(.label))
            .foregroundStyle(.white)
            .frame(width: DS.Size.childIcon, height: DS.Size.childIcon)
            .background(tint, in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous))
            .accessibilityHidden(true)
    }
}
