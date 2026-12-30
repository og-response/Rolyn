import Foundation
import Observation

@MainActor
@Observable
final class AccountFormViewModel {

    enum Avatar: Int, CaseIterable {
        case icon = 0
        case logo = 1
    }

    var name: String = "" {
        didSet { onNameChanged(from: oldValue) }
    }
    var icon: String?
    var iconColorHex: UInt32
    private(set) var logoData: Data?
    private(set) var isSearchingLogo = false
    var avatarPage: Avatar = .icon

    private let original: Account
    let openingBalanceMinor: Int
    let isNew: Bool
    private let logos: any LogoProvider
    private var searchTask: Task<Void, Never>?

    init(account: Account?, currentBalanceMinor: Int?, draft: Account, logos: any LogoProvider) {
        let source = account ?? draft
        self.original = source
        self.openingBalanceMinor = currentBalanceMinor ?? source.initialBalance.amountMinor
        self.isNew = account == nil
        self.logos = logos
        self.name = source.name
        self.icon = account == nil ? nil : source.iconAsset
        self.iconColorHex = source.iconColorHex
        self.logoData = source.imageData
        self.avatarPage = source.imageData != nil ? .logo : .icon
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSave: Bool { !trimmedName.isEmpty }
    var hasLogo: Bool { logoData != nil }

    func selectIcon(_ icon: String?) {
        self.icon = icon
        avatarPage = .icon
    }

    func selectIconColor(_ colorHex: UInt32) {
        self.iconColorHex = colorHex
        avatarPage = .icon
    }

    func dropLogo() {
        searchTask?.cancel()
        isSearchingLogo = false
        logoData = nil
        avatarPage = .icon
    }

    func makeAccount(
        currency: Currency,
        balanceMinor: Int,
        includeInBalance: Bool
    ) -> Account {
        // The field edits the current balance but the store keeps the starting one.
        // Measured from the opening figure, operations synced mid-edit still count.
        let initialMinor = Money.saturatedAdd(
            original.initialBalance.amountMinor,
            Money.saturatedSubtract(balanceMinor, openingBalanceMinor)
        )
        return Account(
            id: original.id,
            workspaceId: original.workspaceId,
            name: trimmedName,
            iconAsset: icon ?? "creditcard.fill",
            iconColorHex: iconColorHex,
            imageData: avatarPage == .logo ? logoData : nil,
            currency: currency,
            initialBalance: Money(amountMinor: initialMinor, currency: currency),
            sortOrder: original.sortOrder,
            includeInBalance: includeInBalance,
            isMain: original.isMain
        )
    }

    // MARK: - Logo lookup

    private func onNameChanged(from oldValue: String) {
        let oldName = oldValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedName != oldName else { return }

        searchTask?.cancel()
        isSearchingLogo = false
        logoData = nil
        avatarPage = .icon

        let query = trimmedName
        guard query.count >= 2 else { return }

        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await self?.searchLogo(for: query)
        }
    }

    private func searchLogo(for query: String) async {
        isSearchingLogo = true
        let found = await logos.logo(forBrand: query)
        guard query == trimmedName else { return }
        isSearchingLogo = false
        guard !Task.isCancelled, let found else { return }
        logoData = found
        avatarPage = .logo
    }
}
