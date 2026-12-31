import SwiftUI
import FoundationModels

enum BankNotificationReadiness: Equatable {
    case ready, turnOnAppleIntelligence, preparing, unsupportedDevice, needsNewerSystem

    static var current: Self {
        guard #available(iOS 27.0, *) else { return .needsNewerSystem }
        return Self(SystemLanguageModel.default.availability)
    }

    @available(iOS 26.0, *)
    init(_ availability: SystemLanguageModel.Availability) {
        switch availability {
        case .available: self = .ready
        case .unavailable(.appleIntelligenceNotEnabled): self = .turnOnAppleIntelligence
        case .unavailable(.deviceNotEligible): self = .unsupportedDevice
        case .unavailable: self = .preparing
        }
    }

    var title: String {
        switch self {
        case .ready: "Apple Intelligence is on"
        case .turnOnAppleIntelligence: "Turn on Apple Intelligence"
        case .preparing: "Apple Intelligence is getting ready"
        case .unsupportedDevice: "Not available on this device"
        case .needsNewerSystem: "Needs a newer iOS"
        }
    }

    var detail: String {
        switch self {
        case .ready: "Rolyn can read your bank notifications on this device."
        case .turnOnAppleIntelligence: "Open Settings → Apple Intelligence & Siri and turn it on, then come back."
        case .preparing: "iOS is still downloading the model. Keep the device on Wi‑Fi and charging, then come back."
        case .unsupportedDevice: "Bank notifications need a device that supports Apple Intelligence."
        case .needsNewerSystem: "Bank notifications need iOS 27 or later and a device that supports Apple Intelligence."
        }
    }
}

struct BankNotificationsView: View {
    @State private var readiness = BankNotificationReadiness.current
    @State private var installURL: URL?
    @State private var errorMessage: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            AuraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("When your bank app sends a payment notification, Rolyn saves the expense for you.")
                        .font(DS.Font.system(size: 15))
                        .foregroundStyle(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    section("Apple Intelligence") {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: readiness == .ready ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .font(DS.Font.system(size: 20, weight: .semibold))
                                .foregroundStyle(readiness == .ready ? DS.Colors.green : DS.Colors.Icon.orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(readiness.title)
                                    .font(DS.Font.system(size: 15, weight: .semibold))
                                    .foregroundStyle(DS.Colors.textPrimary)
                                helpText(readiness.detail)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("bankNotifications.readiness")
                        helpText("Rolyn reads notifications only from the bank app you choose. Apple Intelligence reads the text on this device; it is never sent to Rolyn or anyone else. Rolyn keeps only the payments it finds.")
                    }
                    section("Set up") {
                        step(1, "Add Rolyn Bank", "Tap the button below, choose Shortcuts, then tap Add Shortcut. If Shortcuts asks to replace Rolyn Bank, tap Replace.")
                        step(2, "Choose your bank", "Open Rolyn Bank in Shortcuts and tap Edit. In “When I receive a notification from App”, tap App and pick your bank app.")
                        step(3, "Turn it on", "Tap the arrow next to your bank and turn Automation on. The “Automation is turned off” warning disappears.")
                        Button("Add to Shortcuts", action: install)
                            .buttonStyle(.borderedProminent)
                            .tint(DS.Colors.green)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .disabled(readiness != .ready)
                            .accessibilityIdentifier("bankNotifications.add")
                    }
                    helpText("If you also log Apple Pay payments from Wallet, Rolyn saves a payment once when the amount and shop match.")
                        .padding(.horizontal, 6)
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Bank notifications")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { readiness = BankNotificationReadiness.current }
        }
        .sheet(item: Binding(get: { installURL.map(InstallItem.init) }, set: { installURL = $0?.url })) { item in
            ApplePayShortcutInstaller(url: item.url, onFailure: { message in
                installURL = nil
                errorMessage = message
            }, onHandoff: {}, instructions: "Choose Shortcuts, then tap Add Shortcut. Then pick your bank app in the shortcut and turn its automation on.")
        }
        .alert("Bank notifications", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func install() {
        do { installURL = try ApplePayShortcutPackage.exportURL(for: .bank) }
        catch { errorMessage = error.localizedDescription }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(DS.Font.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colors.textSecondary)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 14, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(DS.Spacing.cardPadding)
                .dsSurfaceCard(cornerRadius: DS.Radius.card)
        }
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(DS.Font.system(size: 12, weight: .bold))
                .foregroundStyle(DS.Colors.green)
                .frame(width: 24, height: 24)
                .background(DS.Colors.leafSoft, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(DS.Font.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                helpText(detail)
            }
        }
    }

    private func helpText(_ text: String) -> some View {
        Text(text)
            .font(DS.Font.system(size: 13))
            .foregroundStyle(DS.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private struct InstallItem: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }
}
