import SwiftUI

struct ActionButtonsView: View {
    @State private var settings = AppSettings.shared
    @Namespace private var previewZoom

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    preview
                    alignmentSection
                    actionsSection
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Action buttons")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var preview: some View {
        AddTransactionFloatingButton(
            showsScan: settings.showsReceiptScanButton,
            showsVoice: settings.voiceEntry,
            zoom: previewZoom,
            onScan: {},
            onVoice: {},
            onAdd: {}
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .frame(maxWidth: .infinity, alignment: previewAlignment)
        .padding(.horizontal, 20)
        .frame(height: 140)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
        .animation(DS.Motion.snappy, value: settings.showsReceiptScanButton)
        .animation(DS.Motion.snappy, value: settings.voiceEntry)
        .animation(DS.Motion.snappy, value: settings.actionButtonAlignment)
    }

    private var previewAlignment: Alignment {
        switch settings.actionButtonAlignment {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    private var alignmentSection: some View {
        HStack {
            Text("Alignment")
                .font(DS.Font.system(size: 16, weight: .medium))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer()
            Menu {
                ForEach(AppSettings.ActionButtonAlignment.allCases) { option in
                    Button(option.title) { settings.actionButtonAlignment = option }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(settings.actionButtonAlignment.title)
                        .font(DS.Font.system(size: 16))
                        .foregroundStyle(DS.Colors.textPrimary)
                        .fixedSize()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(DS.Font.system(size: 12, weight: .semibold))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 56)
        .dsSurfaceCard(cornerRadius: DS.Radius.card)
    }

    private var actionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Actions")
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.leading, 6)

            toggleRow(
                icon: "doc.text.viewfinder",
                tint: DS.Colors.Icon.blue,
                title: "Receipt scanner",
                subtitle: "Scan a receipt straight into a transaction",
                isOn: Binding(
                    get: { settings.showsReceiptScanButton },
                    set: { settings.showsReceiptScanButton = $0 }
                )
            )
            .dsSurfaceCard(cornerRadius: DS.Radius.card)

            toggleRow(
                icon: "mic.fill",
                tint: DS.Colors.Icon.indigo,
                title: "Voice entry",
                subtitle: "Talk to Olyn; speech is recognized on this device",
                isOn: Binding(
                    get: { settings.voiceEntry },
                    set: { settings.voiceEntry = $0 }
                )
            )
            .dsSurfaceCard(cornerRadius: DS.Radius.card)

            if settings.voiceEntry {
                VoiceLanguageRow()
                    .dsSurfaceCard(cornerRadius: DS.Radius.card)
            }

            Text("The + button is always available.")
                .font(DS.Font.system(size: 13))
                .foregroundStyle(DS.Colors.textTertiary)
                .padding(.leading, 6)
        }
    }

    private func toggleRow(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(DS.Font.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(
                    tint,
                    in: RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(DS.Font.system(size: 15, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(subtitle)
                    .font(DS.Font.system(size: 13))
                    .foregroundStyle(DS.Colors.textTertiary)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(DS.Colors.Icon.green)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 62)
        .contentShape(Rectangle())
    }
}

private struct VoiceLanguageRow: View {
    @AppStorage("olynVoiceLanguage") private var code = VoiceLanguage.preferred.rawValue
    @State private var languages: [VoiceLanguage] = []
    @State private var installed: Bool??
    @State private var downloading = false
    @State private var failed = false

    private var language: VoiceLanguage { VoiceLanguageModels.resolved(code) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Speech language", selection: Binding(get: { language.rawValue }, set: { code = $0 })) {
                ForEach(languages.isEmpty ? [language] : languages) { Text($0.title).tag($0.rawValue) }
            }
            .accessibilityIdentifier("settings.voiceLanguage")
            HStack {
                Text(status).font(DS.Font.system(size: 13)).foregroundStyle(DS.Colors.textSecondary)
                Spacer()
                if installed == .some(false) || failed {
                    Button(downloading ? "Downloading…" : "Download") { download() }
                        .disabled(downloading)
                        .accessibilityIdentifier("settings.voiceLanguage.download")
                }
            }
        }
        .padding(14)
        .task { languages = await VoiceLanguageModels.available() }
        .task(id: code) { failed = false; installed = await VoiceLanguageModels.isInstalled(language) }
    }

    private var status: String {
        if failed { return "Download failed. Check the connection." }
        switch installed {
        case .none: return "Checking…"
        case .some(.none): return "Not available offline on this device"
        case .some(.some(true)): return "Ready offline"
        case .some(.some(false)): return downloading ? "Downloading the speech model…" : "Speech model not downloaded"
        }
    }

    private func download() {
        downloading = true
        Task {
            defer { downloading = false }
            do {
                try await VoiceLanguageModels.install(language)
                installed = await VoiceLanguageModels.isInstalled(language)
            } catch { failed = true }
        }
    }
}
