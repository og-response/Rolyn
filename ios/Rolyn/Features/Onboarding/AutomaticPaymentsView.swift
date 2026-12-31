import SwiftUI
import UIKit

struct AutomaticPaymentsView: View {
    let deps: AppDependencies

    @Environment(\.openURL) private var openURL

    private static var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    static var isAvailable: Bool {
        #if targetEnvironment(macCatalyst)
        false
        #else
        if #available(iOS 27.0, *) { true } else { isPhone }
        #endif
    }

    var body: some View {
        ZStack {
            DS.Colors.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: DS.Spacing.l) {
                    VStack(spacing: 0) {
                        if Self.isPhone {
                            NavigationLink { ApplePayAutomationView(deps: deps) } label: {
                                row("wallet.bifold.fill", 0x5A5AD6, "Apple Pay", "Each purchase from Wallet")
                            }
                            .accessibilityIdentifier("automatic.applePay")
                        }
                        if #available(iOS 27.0, *) {
                            NavigationLink { BankNotificationsView() } label: {
                                row("building.columns.fill", 0x3A9737, "Bank notifications", "Payments your bank app reports")
                            }
                            .accessibilityIdentifier("automatic.bank")
                        }
                    }
                    .buttonStyle(.dsRow)
                    .padding(.vertical, DS.Spacing.xs)
                    .dsSurfaceCard()

                    if #available(iOS 27.0, *), Self.isPhone { messages }
                }
                .padding(.horizontal, DS.Spacing.margin)
                .padding(.vertical, DS.Spacing.l)
                .frame(maxWidth: OnboardingLayout.width)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Without typing")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ icon: String, _ colorHex: UInt32, _ title: String, _ detail: String) -> some View {
        HStack(spacing: DS.Spacing.m) {
            CategoryAvatar(icon: icon, colorHex: colorHex, size: DS.Size.rowIcon)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(DS.Font.role(.body))
                    .foregroundStyle(DS.Colors.textPrimary)
                Text(detail)
                    .font(DS.Font.role(.caption))
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Spacer(minLength: DS.Spacing.s)
            Image(systemName: "chevron.right")
                .font(DS.Font.role(.caption))
                .foregroundStyle(DS.Colors.textSecondary)
        }
        .padding(.horizontal, DS.Spacing.m)
        .frame(minHeight: DS.Size.row)
        .contentShape(Rectangle())
    }

    private var messages: some View {
        VStack(spacing: DS.Spacing.s) {
            HomeSectionHeader(title: "Bank SMS")
            VStack(alignment: .leading, spacing: DS.Spacing.m) {
                step(1, "In Shortcuts, create an automation for Message and choose your bank as the sender.")
                step(2, "Add the action Log Bank Message from Rolyn.")
                step(3, "Set its Text to Shortcut Input and let the automation run immediately.")
                Button("Open Shortcuts") {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
                .font(DS.Font.role(.label))
                .foregroundStyle(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: DS.Size.secondaryButton)
                .background(DS.Colors.tray, in: Capsule())
                .buttonStyle(.dsPressable)
                .accessibilityIdentifier("automatic.shortcuts")
            }
            .padding(DS.Spacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsSurfaceCard()
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.m) {
            Text("\(number)")
                .font(DS.Font.role(.amount))
                .foregroundStyle(DS.Colors.accent)
            Text(text)
                .font(DS.Font.role(.label).weight(.regular))
                .foregroundStyle(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
