import XCTest
@testable import Rolyn

@MainActor
final class AccountFormViewModelTests: XCTestCase {

    func testFoundLogoIsSelectedAndSaved() async throws {
        let logo = Data([1, 2, 3, 4])
        let viewModel = AccountFormViewModel(
            account: nil,
            currentBalanceMinor: nil,
            draft: makeDraft(),
            logos: StubAccountLogoProvider(data: logo)
        )

        viewModel.name = "Primary Account"
        try await Task.sleep(for: .milliseconds(350))

        XCTAssertEqual(viewModel.logoData, logo)
        XCTAssertEqual(viewModel.avatarPage, .logo)
        XCTAssertEqual(
            viewModel.makeAccount(currency: .pln, balanceMinor: 0, includeInBalance: true).imageData,
            logo
        )
    }

    func testChoosingIconDoesNotSaveFoundLogo() async throws {
        let viewModel = AccountFormViewModel(
            account: nil,
            currentBalanceMinor: nil,
            draft: makeDraft(),
            logos: StubAccountLogoProvider(data: Data([1, 2, 3]))
        )

        viewModel.name = "Primary Account"
        try await Task.sleep(for: .milliseconds(350))
        viewModel.selectIcon("building.columns.fill")

        let account = viewModel.makeAccount(
            currency: .pln,
            balanceMinor: 0,
            includeInBalance: true
        )
        XCTAssertEqual(account.iconAsset, "building.columns.fill")
        XCTAssertNil(account.imageData)
    }

    func testSavePreservesDraftWorkspace() {
        let workspaceId = UUID()
        let draft = Account(
            id: UUID(), workspaceId: workspaceId, name: "",
            iconAsset: "creditcard.fill", currency: .pln,
            initialBalance: Money(amountMinor: 0, currency: .pln), sortOrder: 0
        )
        let viewModel = AccountFormViewModel(
            account: nil,
            currentBalanceMinor: nil,
            draft: draft,
            logos: StubAccountLogoProvider(data: nil)
        )

        viewModel.name = "Business card"

        XCTAssertEqual(
            viewModel.makeAccount(
                currency: .pln, balanceMinor: 0, includeInBalance: true
            ).workspaceId,
            workspaceId
        )
    }

    func testSettingsEditorOpensOnTheListBalanceAndSavesItAsCurrent() async throws {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        let card = Account(
            id: UUID(), name: "Main card", iconAsset: "creditcard.fill", currency: .usd,
            initialBalance: Money(amountMinor: -100_000, currency: .usd), sortOrder: 1
        )
        try await deps.accounts.save(card)
        try await deps.transactions.save([
            operation(1_200_000, .income, on: card.id),
            operation(234_500, .expense, on: card.id)
        ])
        let accounts = AccountsViewModel(deps: deps)
        await accounts.load()

        accounts.startEdit(id: card.id)
        let form = AccountFormViewModel(
            account: accounts.editing,
            currentBalanceMinor: accounts.editingBalanceMinor,
            draft: accounts.makeDraft(),
            logos: StubAccountLogoProvider(data: nil)
        )
        XCTAssertEqual(form.openingBalanceMinor, 865_500)
        XCTAssertEqual(
            accounts.rows.first { $0.id == card.id }?.balanceText,
            Formatters.money(minor: 865_500, currency: .usd)
        )

        await accounts.save(form.makeAccount(currency: .usd, balanceMinor: 1_000_000, includeInBalance: true))

        let balances = try await deps.transactions.balancesByAccount(accountIds: [card.id])
        XCTAssertEqual(balances[card.id], 1_000_000)
        XCTAssertEqual(
            accounts.rows.first { $0.id == card.id }?.balanceText,
            Formatters.money(minor: 1_000_000, currency: .usd)
        )
    }

    private func operation(_ minor: Int, _ kind: TransactionKind, on accountId: UUID) -> Transaction {
        Transaction(
            id: UUID(), money: Money(amountMinor: minor, currency: .usd), kind: kind,
            date: Date(timeIntervalSince1970: 1_753_000_000), accountId: accountId,
            categoryId: nil, comment: "", needsReview: false, recurringRuleId: nil
        )
    }

    private func makeDraft() -> Account {
        Account(
            id: UUID(),
            name: "",
            iconAsset: "creditcard.fill",
            currency: .pln,
            initialBalance: Money(amountMinor: 0, currency: .pln),
            sortOrder: 0
        )
    }
}

private struct StubAccountLogoProvider: LogoProvider {
    let data: Data?

    func logo(forBrand name: String) async -> Data? {
        data
    }
}
