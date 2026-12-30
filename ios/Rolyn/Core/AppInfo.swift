import SwiftUI

enum AppInfo {
    static let authorName = "Sharky"
    static let authorFlag = "🇵🇱"

    static var versionLine: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Version \(version) (\(build))"
    }

    static var madeWith: LocalizedStringKey {
        guard !authorName.isEmpty else { return "Made with ❤️" }
        return "Made with ❤️ by **\(authorName)** from \(authorFlag)"
    }

    struct Change: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let detail: String
    }

    static let changes: [Change] = [
        Change(
            icon: "paintpalette.fill",
            title: "A new look",
            detail: "Home opens with what is free to spend until payday, your budgets and the next payment."
        ),
        Change(
            icon: "person.2.fill",
            title: "Shared workspaces",
            detail: "Create a shared budget in Settings → Workspaces and invite another iCloud user."
        ),
        Change(
            icon: "externaldrive.badge.icloud",
            title: "Backups",
            detail: "A daily copy on this device and in iCloud Drive, restored in one tap."
        ),
        Change(
            icon: "square.and.arrow.down",
            title: "Bank statement import",
            detail: "Bring in CSV and Excel files from your bank without doubling anything."
        ),
        Change(
            icon: "dollarsign.circle",
            title: "Multiple currencies",
            detail: "Set a main currency; each account keeps its own."
        ),
        Change(
            icon: "bell.badge",
            title: "Payment reminders",
            detail: "A notification before a subscription charges."
        ),
        Change(
            icon: "doc.text.viewfinder",
            title: "Receipt scanning",
            detail: "Scan a receipt straight into an expense."
        ),
        Change(
            icon: "creditcard",
            title: "Apple Pay logging",
            detail: "Turn Apple Pay purchases into expenses automatically."
        ),
        Change(
            icon: "chart.pie",
            title: "Budgets & subscriptions",
            detail: "Set limits and keep recurring payments in view."
        ),
    ]
}
