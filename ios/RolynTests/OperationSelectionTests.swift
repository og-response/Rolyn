import XCTest
@testable import Rolyn

final class OperationSelectionTests: XCTestCase {
    private let rows = (0..<6).map { _ in UUID() }

    func testArrowsMoveTheCursorWithoutSelecting() {
        var selection = RowSelection()
        selection.move(by: 1, in: rows, extends: false)
        XCTAssertEqual(selection.cursor, rows[0])
        selection.move(by: -1, in: rows, extends: false)
        XCTAssertEqual(selection.cursor, rows[0])
        for _ in 0..<9 { selection.move(by: 1, in: rows, extends: false) }
        XCTAssertEqual(selection.cursor, rows[5])
        XCTAssertFalse(selection.isActive)
        selection.toggleCursor(in: rows)
        XCTAssertEqual(selection.ids, [rows[5]])
        selection.toggleCursor(in: rows)
        XCTAssertFalse(selection.isActive)
    }

    @MainActor
    func testListTakesKeysOnlyWhileActive() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let view = ListKeysView()
        var pressed: [ListKeys.Key] = []
        view.onKey = { pressed.append($0) }
        window.rootViewController?.view.addSubview(view)
        XCTAssertNil(view.keyCommands)
        view.isActive = true
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(view.isFirstResponder)
        let expected: [(String, UIKeyModifierFlags, ListKeys.Key)] = [
            (UIKeyCommand.inputDownArrow, [], .move(1, extends: false)),
            (UIKeyCommand.inputUpArrow, .shift, .move(-1, extends: true)),
            ("\r", [], .open), (" ", [], .toggle), ("\u{8}", [], .delete),
            (UIKeyCommand.inputDelete, [], .delete), (UIKeyCommand.inputEscape, [], .cancel),
        ]
        for (input, modifiers, key) in expected {
            let command = try XCTUnwrap(view.keyCommands?.first { $0.input == input && $0.modifierFlags == modifiers })
            XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(command.action), to: nil, from: command, for: nil))
            XCTAssertEqual(pressed.last, key)
        }
        XCTAssertTrue(UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil))
        XCTAssertEqual(pressed.last, .selectAll)
        view.isActive = false
        XCTAssertFalse(view.isFirstResponder)
        XCTAssertNil(view.keyCommands)
    }

    func testShiftArrowsGrowAndShrinkFromTheStartingRow() {
        var selection = RowSelection()
        selection.move(by: 1, in: rows, extends: false)
        selection.move(by: 1, in: rows, extends: false)
        selection.move(by: 1, in: rows, extends: true)
        selection.move(by: 1, in: rows, extends: true)
        XCTAssertEqual(selection.ids, Set(rows[1...3]))
        selection.move(by: -1, in: rows, extends: true)
        XCTAssertEqual(selection.ids, Set(rows[1...2]))
    }

    func testShiftClickSelectsARangeAndCommandClickToggles() {
        var selection = RowSelection()
        selection.click(rows[1], in: rows, extends: false)
        selection.click(rows[4], in: rows, extends: true)
        XCTAssertEqual(selection.ids, Set(rows[1...4]))
        selection.click(rows[2], in: rows, extends: false)
        XCTAssertEqual(selection.ids, [rows[1], rows[3], rows[4]])
        selection.selectAll(rows)
        XCTAssertEqual(selection.ids.count, 6)
        selection.keep(Array(rows[0...1]))
        XCTAssertEqual(selection.ids, Set(rows[0...1]))
        selection.clear()
        XCTAssertFalse(selection.isActive)
    }

    func testCursorStaysNearDeletedRows() {
        var selection = RowSelection()
        selection.placeCursor(after: [rows[2], rows[3]], in: rows)
        XCTAssertEqual(selection.cursor, rows[4])
        selection.placeCursor(after: [rows[5]], in: rows)
        XCTAssertEqual(selection.cursor, rows[4])
        selection.placeCursor(after: Set(rows), in: rows)
        XCTAssertNil(selection.cursor)
    }

    @MainActor
    private func makeDeps() async throws -> (AppDependencies, UndoManager, Account) {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        let manager = UndoManager()
        manager.groupsByEvent = false
        deps.edits.undoManager = { manager }
        let account = try await deps.activeScope().anchorAccount
        return (deps, manager, try XCTUnwrap(account))
    }

    @MainActor
    private func grouped(_ manager: UndoManager, _ body: () async throws -> Void) async throws {
        manager.beginUndoGrouping()
        try await body()
        manager.endUndoGrouping()
    }

    private func expense(_ minor: Int, _ account: Account) -> Transaction {
        Transaction(id: UUID(), money: Money(amountMinor: minor, currency: account.currency), kind: .expense, date: Date(),
                    accountId: account.id, categoryId: Rolyn.Category.uncategorizedId, comment: "Item \(minor)",
                    needsReview: false, recurringRuleId: nil)
    }

    @MainActor
    private func amounts(_ deps: AppDependencies) async throws -> [Int] {
        try await deps.transactions.recent(limit: 50, accountIds: nil).map(\.money.amountMinor).sorted()
    }

    @MainActor
    func testUndoAndRedoCoverAddingEditingAndDeleting() async throws {
        let (deps, manager, account) = try await makeDeps()
        let first = expense(100, account), second = expense(200, account)
        try await grouped(manager) { try await deps.edits.save([first, second]) }
        XCTAssertEqual(manager.undoActionName, "Add 2 Operations")
        var edited = first
        edited.money.amountMinor = 150
        try await grouped(manager) { try await deps.edits.save([edited]) }
        try await grouped(manager) { try await deps.edits.delete([first.id, second.id]) }
        var current = try await amounts(deps)
        XCTAssertEqual(current, [])

        for expected in [[150, 200], [100, 200], []] {
            manager.undo()
            await deps.edits.settled()
            current = try await amounts(deps)
            XCTAssertEqual(current, expected)
        }
        XCTAssertFalse(manager.canUndo)
        for expected in [[100, 200], [150, 200], []] {
            manager.redo()
            await deps.edits.settled()
            current = try await amounts(deps)
            XCTAssertEqual(current, expected)
        }
        let balances = try await deps.transactions.balancesByAccount(accountIds: nil)
        XCTAssertEqual(balances[account.id] ?? 0, 0)
    }

    @MainActor
    func testUndoDoesNotReviveOperationsOfADeletedAccount() async throws {
        let (deps, manager, account) = try await makeDeps()
        let kept = expense(100, account)
        try await deps.accounts.save(Account(
            id: UUID(), name: "Second", iconAsset: "banknote.fill", currency: account.currency,
            initialBalance: Money(amountMinor: 0, currency: account.currency), sortOrder: 1, isMain: false
        ))
        try await grouped(manager) { try await deps.edits.save([kept]) }
        try await grouped(manager) { try await deps.edits.delete([kept.id]) }
        try await deps.accounts.deleteAccount(id: account.id)
        manager.undo()
        await deps.edits.settled()
        let current = try await amounts(deps)
        XCTAssertEqual(current, [])
    }

    @MainActor
    func testListDeletesAndRecategorizesTheSelection() async throws {
        let (deps, manager, account) = try await makeDeps()
        manager.groupsByEvent = true
        let rows = [100, 200, 300].map { expense($0, account) }
        try await deps.transactions.save(rows)
        let model = OperationsListViewModel(deps: deps)
        await model.start()
        XCTAssertEqual(model.order.count, 3)
        model.selection.click(rows[0].id, in: model.order, extends: false)
        model.selection.click(rows[1].id, in: model.order, extends: false)
        XCTAssertEqual(model.selectionTitle, "2 selected")
        XCTAssertEqual(model.selectionCategoryKind, .expense)
        let target = try XCTUnwrap(model.allCategories.first { !$0.isSystem && $0.parentId == nil })
        let changed = await model.recategorizeSelection(target.id, subcategoryId: nil)
        XCTAssertTrue(changed)
        XCTAssertFalse(model.selection.isActive)
        XCTAssertEqual(model.transaction(id: rows[0].id)?.categoryId, target.id)
        XCTAssertEqual(model.transaction(id: rows[2].id)?.categoryId, Rolyn.Category.uncategorizedId)

        let deleted = await model.delete(ids: [rows[0].id, rows[2].id])
        XCTAssertTrue(deleted)
        XCTAssertEqual(model.order, [rows[1].id])
    }

    @MainActor
    func testListOpenedOnAGroupStaysOnThatGroup() async throws {
        let (deps, _, account) = try await makeDeps()
        let scope = try await deps.activeScope()
        let categories = try await deps.categories.all(workspaceId: scope.workspace.id).filter { !$0.isSystem && $0.parentId == nil }
        let member = try XCTUnwrap(categories.first)
        let group = CategoryGroup(id: UUID(), name: "Home", icon: "house.fill", colorHex: 0xFF0000)
        try await deps.categories.saveGroup(group, members: [member.id], workspaceId: scope.workspace.id)
        var inside = expense(100, account)
        inside.categoryId = member.id
        try await deps.transactions.save([inside, expense(200, account)])
        let model = OperationsListViewModel(deps: deps, filter: .category(group.id, scope: .includingChildren))
        await model.start()
        XCTAssertEqual(model.order, [inside.id])
    }
}
