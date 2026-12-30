import Foundation
import Observation

@MainActor
@Observable
final class AccountsViewModel {

    struct Row: Identifiable, Hashable {
        let id: UUID
        var name: String
        var icon: String
        var iconColorHex: UInt32
        var imageData: Data?
        var balanceText: String
        var currencyCode: String
        var includeInBalance: Bool
        var isMain: Bool
    }

    private(set) var rows: [Row] = []
    private(set) var isLoaded = false

    var editing: Account?
    var showForm = false
    var pendingDelete: (account: Account, affected: Int, isLast: Bool)?
    var showDeleteConfirmation = false
    var errorMessage: String?

    private var accounts: [Account] = []
    private var balances: [UUID: Int] = [:]
    private var workspaceId: UUID?
    private let deps: AppDependencies
    private let settings: AppSettings

    init(deps: AppDependencies, settings injectedSettings: AppSettings? = nil) {
        self.deps = deps
        self.settings = injectedSettings ?? .shared
    }

    var canDelete: Bool { !accounts.isEmpty }

    var editingBalanceMinor: Int? { editing.flatMap { balances[$0.id] } }

    var deleteMessage: String {
        guard let pendingDelete else { return "" }
        let operations = pendingDelete.affected == 0
            ? ""
            : " and its \(pendingDelete.affected) operation\(pendingDelete.affected == 1 ? "" : "s")"
        let fallback = pendingDelete.isLast
            ? " A new empty Cash account will be created automatically."
            : pendingDelete.account.isMain
                ? " Another account will become Main automatically."
                : ""
        return "“\(pendingDelete.account.name)”\(operations) will be permanently deleted.\(fallback)"
    }

    func load() async {
        do {
            let scope = try await deps.activeScope(settings: settings)
            let all = scope.accounts
            let balances = try await deps.transactions.balancesByAccount(
                accountIds: all.map(\.id)
            )
            workspaceId = scope.workspace.id
            accounts = all
            self.balances = balances
            rows = all.map { account in
                Row(
                    id: account.id,
                    name: account.name,
                    icon: account.iconAsset.isEmpty ? "creditcard.fill" : account.iconAsset,
                    iconColorHex: account.iconColorHex,
                    imageData: account.imageData,
                    balanceText: Formatters.money(
                        minor: balances[account.id] ?? account.initialBalance.amountMinor,
                        currency: account.currency
                    ),
                    currencyCode: account.currency.code,
                    includeInBalance: account.includeInBalance,
                    isMain: account.isMain
                )
            }
            isLoaded = true
        } catch {
            errorMessage = "Couldn't load accounts"
        }
    }

    var showsPaywall = false

    func startCreate() {
        guard FreeTier.isPro() || accounts.count < FreeTier.accounts else {
            showsPaywall = true
            return
        }
        editing = nil
        showForm = true
    }

    func startEdit(id: UUID) {
        editing = accounts.first { $0.id == id }
        showForm = true
    }

    func save(_ account: Account) async {
        do {
            try await deps.accounts.save(account)
            deps.invalidateTransactionEntryData()
            settings.selectedAccountId = account.id
            await load()
        } catch {
            errorMessage = "Couldn't save account"
        }
    }

    func moveRow(from: Int, to: Int) {
        guard rows.indices.contains(from), rows.indices.contains(to), from != to else { return }
        let row = rows.remove(at: from)
        rows.insert(row, at: to)

        let position = Dictionary(keepingFirst: rows.enumerated().map { ($1.id, $0) })
        accounts.sort { (position[$0.id] ?? 0) < (position[$1.id] ?? 0) }
        for index in accounts.indices { accounts[index].sortOrder = index }
    }

    func persistOrder() async {
        do {
            try await deps.accounts.reorder(ids: rows.map(\.id))
            deps.invalidateTransactionEntryData()
        } catch {
            errorMessage = "Couldn't save the new order"
            await load()
        }
    }

    func requestDelete(id: UUID) async {
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        // Never show a "0 operations" dialog when the count query actually
        // failed — the user could delete real data believing nothing is lost.
        let affected: Int
        do {
            affected = try await deps.accounts.transactionCount(accountId: id)
        } catch {
            errorMessage = "Couldn't check this account's operations. Please try again."
            return
        }
        pendingDelete = (account, affected, accounts.count == 1)
        showDeleteConfirmation = true
    }

    func cancelDelete() {
        showDeleteConfirmation = false
        pendingDelete = nil
    }

    func confirmDelete() async {
        guard let target = pendingDelete?.account else { return }
        showDeleteConfirmation = false
        pendingDelete = nil
        do {
            try await deps.accounts.deleteAccount(id: target.id)
            deps.invalidateTransactionEntryData()
            let deletedSelectedAccount = settings.selectedAccountId == target.id
            await load()
            if deletedSelectedAccount {
                settings.selectedAccountId = accounts.first(where: \.isMain)?.id ?? accounts.first?.id
                HomeSnapshotCache.clear()
            }
        } catch {
            errorMessage = "Couldn't delete account"
        }
    }

    func makeMain(id: UUID) async {
        guard let account = accounts.first(where: { $0.id == id }), !account.isMain else { return }
        do {
            try await deps.accounts.setMainAccount(id: id)
            deps.invalidateTransactionEntryData()
            settings.selectedAccountId = id
            HomeSnapshotCache.clear()
            await load()
        } catch {
            errorMessage = "Couldn't change the Main account"
        }
    }

    func makeDraft() -> Account {
        .draft(after: accounts, workspaceId: workspaceId ?? Workspace.defaultId)
    }
}
