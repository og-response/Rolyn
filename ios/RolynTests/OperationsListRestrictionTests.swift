import XCTest
@testable import Rolyn

/// The Statistics breakdown drills into this screen: one category row, one
/// period. Both the pre-filter and the period restriction have to hold without
/// disturbing the unrestricted list Home still opens.
@MainActor
final class OperationsListRestrictionTests: XCTestCase {

    /// Fixed so the assertions never depend on the day the suite runs.
    private let anchor = Date(timeIntervalSince1970: 1_753_000_000)

    func testSkipReviewKeepsOperationsAndBalances() async throws {
        let (deps, account) = try await makeDeps()
        var first = expense(1200, on: anchor, account: account, comment: "First")
        var second = expense(3400, on: anchor, account: account, comment: "Second")
        first.needsReview = true
        second.needsReview = true
        try await deps.transactions.save([first, second])
        let before = try await deps.transactions.balancesByAccount()
        let vm = OperationsListViewModel(deps: deps, reviewOnly: true)
        await vm.start()
        let skippedOne = await vm.skipReview(id: first.id)
        XCTAssertTrue(skippedOne)
        let remaining = try await deps.transactions.reviewTransactions(accountIds: [account.id])
        XCTAssertEqual(remaining.map(\.id), [second.id])
        let skippedAll = await vm.skipReview()
        XCTAssertTrue(skippedAll)
        let pending = try await deps.transactions.reviewTransactions(accountIds: [account.id])
        XCTAssertTrue(pending.isEmpty)
        let saved = try await deps.transactions.recent(limit: 10)
        XCTAssertEqual(Set(saved.map(\.id)), Set([first.id, second.id]))
        let after = try await deps.transactions.balancesByAccount()
        XCTAssertEqual(before, after)
        XCTAssertTrue(vm.sections.isEmpty)
    }

    // MARK: - Paging

    /// Regression guard: the unrestricted screen is the paged one. Teaching it a
    /// period must not have turned every opening of Activity into one fat query
    /// over the whole history.
    func testAnUnrestrictedScreenStillPagesFiftyAtATime() async throws {
        let (deps, account) = try await makeDeps()
        for day in 0..<60 {
            try await deps.transactions.save(
                expense(100 + day, on: date(daysBefore: day), account: account, comment: "tx-\(day)")
            )
        }

        let viewModel = OperationsListViewModel(deps: deps)
        await viewModel.start()

        XCTAssertEqual(itemCount(viewModel), 50, "the first page is exactly pageSize")
        XCTAssertTrue(viewModel.hasMore, "there is more data beyond a full page")
        XCTAssertEqual(viewModel.periodTitle, "", "an unbounded screen has nothing to announce")

        let lastOfFirstPage = try XCTUnwrap(lastItem(viewModel))
        await viewModel.loadMoreIfNeeded(currentItem: lastOfFirstPage)

        XCTAssertEqual(itemCount(viewModel), 60, "the second page reads the rest")
        XCTAssertFalse(viewModel.hasMore, "a partial page means the end of the data")
    }

    func testPickingADayNarrowsAndPickingItAgainShowsEverything() async throws {
        let (deps, account) = try await makeDeps()
        for day in 0..<5 {
            try await deps.transactions.save(
                expense(100 + day, on: date(daysBefore: day), account: account, comment: "tx-\(day)")
            )
        }
        let viewModel = OperationsListViewModel(deps: deps)
        await viewModel.start()
        XCTAssertEqual(viewModel.navTitle, "Operations", "nothing picked yet: the whole history")
        XCTAssertEqual(itemCount(viewModel), 5)

        await viewModel.selectDay(date(daysBefore: 2))
        XCTAssertEqual(itemCount(viewModel), 1)
        XCTAssertNotEqual(viewModel.navTitle, "Operations")

        await viewModel.shiftWeek(by: 0)
        XCTAssertEqual(itemCount(viewModel), 1, "paging the strip keeps the picked day")

        await viewModel.selectDay(date(daysBefore: 2))
        XCTAssertEqual(viewModel.navTitle, "Operations")
        XCTAssertEqual(itemCount(viewModel), 5, "a second tap lets go of the day")
    }

    /// A period is bounded by construction, so it is read in one query. If the
    /// infinite-scroll path still fired, scrolling would drag in the months the
    /// user never opened.
    func testARangeRestrictedScreenShowsOnlyItsPeriodAndDoesNotPage() async throws {
        let (deps, account) = try await makeDeps()
        for day in 10..<70 {
            try await deps.transactions.save(
                expense(100 + day, on: date(daysBefore: day), account: account, comment: "old-\(day)")
            )
        }
        for day in [0, 2, 6] {
            try await deps.transactions.save(
                expense(500, on: date(daysBefore: day), account: account, comment: "inside-\(day)")
            )
        }
        let range = date(daysBefore: 6)...anchor

        let viewModel = OperationsListViewModel(deps: deps, restrictedTo: range)
        await viewModel.start()

        XCTAssertEqual(
            titles(viewModel).sorted(), ["inside-0", "inside-2", "inside-6"],
            "exactly the period is visible, bounds inclusive"
        )
        XCTAssertFalse(viewModel.hasMore, "the period is fully read — nothing more to load")

        let oldest = try XCTUnwrap(lastItem(viewModel))
        await viewModel.loadMoreIfNeeded(currentItem: oldest)

        XCTAssertEqual(itemCount(viewModel), 3, "scrolling does not pull in transactions outside the period")
    }

    /// A restricted screen has to say what it is showing, and "AUGUST" over a
    /// single week would claim four times what is on screen.
    func testARestrictedScreenNamesThePeriodItShows() async throws {
        let deps = AppDependencies(inMemory: true)
        let calendar = Calendar.current
        let month = try XCTUnwrap(calendar.dateInterval(of: .month, for: anchor))
        let wholeMonth = month.start...month.end.addingTimeInterval(-1)

        XCTAssertEqual(
            OperationsListViewModel(deps: deps, restrictedTo: wholeMonth).periodTitle,
            Self.monthTitle(of: anchor),
            "a whole month calls itself a month"
        )
        XCTAssertNotEqual(
            OperationsListViewModel(deps: deps, restrictedTo: date(daysBefore: 6)...anchor).periodTitle,
            Self.monthTitle(of: anchor),
            "a week does not pose as a month"
        )
        XCTAssertEqual(
            OperationsListViewModel(deps: deps).periodTitle, "",
            "with no limit the header has nothing to say"
        )
    }

    // MARK: - Category scope

    /// Tapping a parent row on the breakdown means "this category and everything
    /// filed under it" — a subcategory's spending is the parent's spending.
    func testAParentRowIncludesEverythingFiledUnderIt() async throws {
        let (deps, _, tree) = try await makeTree()

        let viewModel = OperationsListViewModel(
            deps: deps,
            filter: .category(tree.parent, scope: .includingChildren)
        )
        await viewModel.start()

        XCTAssertEqual(
            titles(viewModel).sorted(), ["market", "parent", "sibling"],
            "the parent takes its own spending and both subcategories' spending"
        )
    }

    /// The parent's own row on the breakdown is its remainder — what it spent
    /// without itemising it into a subcategory. Anything else double-counts.
    func testAParentsRemainderRowExcludesItsSubcategories() async throws {
        let (deps, _, tree) = try await makeTree()

        let viewModel = OperationsListViewModel(
            deps: deps,
            filter: .category(tree.parent, scope: .exact)
        )
        await viewModel.start()

        XCTAssertEqual(
            titles(viewModel), ["parent"],
            "the parent remainder is only transactions with no subcategory"
        )
    }

    /// A subcategory row is the narrowest thing on the breakdown: neither its
    /// siblings nor the parent's own spending belongs to it.
    func testASubcategoryRowExcludesItsSiblingsAndItsParent() async throws {
        let (deps, _, tree) = try await makeTree()

        let viewModel = OperationsListViewModel(
            deps: deps,
            filter: .category(tree.child, scope: .exact)
        )
        await viewModel.start()

        XCTAssertEqual(
            titles(viewModel), ["market"],
            "a subcategory takes neither a sibling nor the parent remainder"
        )
    }

    /// The importer files a transaction straight onto a child category and leaves
    /// `subcategoryId` nil. Statistics rolls that row up to the parent through the
    /// category tree, so the list the parent row opens has to reach it too — a
    /// total that the list cannot account for has nothing on screen to explain it.
    func testATransactionFiledStraightOntoAChildStillBelongsToTheParent() async throws {
        let (deps, account, tree) = try await makeTree()
        try await deps.transactions.save(expense(
            6_000, on: anchor, account: account, comment: "imported", categoryId: tree.child
        ))

        let parentRow = OperationsListViewModel(
            deps: deps, filter: .category(tree.parent, scope: .includingChildren)
        )
        await parentRow.start()
        XCTAssertEqual(
            titles(parentRow).sorted(), ["imported", "market", "parent", "sibling"],
            "the parent reaches a transaction booked directly on a subcategory"
        )

        let childRow = OperationsListViewModel(
            deps: deps, filter: .category(tree.child, scope: .exact)
        )
        await childRow.start()
        XCTAssertEqual(
            titles(childRow).sorted(), ["imported", "market"],
            "for a subcategory both booking forms are its own spending"
        )

        let remainderRow = OperationsListViewModel(
            deps: deps, filter: .category(tree.parent, scope: .exact)
        )
        await remainderRow.start()
        XCTAssertEqual(
            titles(remainderRow), ["parent"],
            "the parent remainder does not take what is already counted for a subcategory"
        )
    }

    /// A transaction with no category at all is counted under "Uncategorized" by
    /// the breakdown, so that row has a real total — and an uncategorized total is
    /// exactly what a user drills into. The list it opens has to hold those rows,
    /// and a period made of them has to be able to offer the chip.
    func testATransactionWithNoCategoryAtAllBelongsToUncategorized() async throws {
        let (deps, account, _) = try await makeTree()
        try await deps.transactions.save(expense(
            7_000, on: anchor, account: account, comment: "uncategorized"
        ))

        let viewModel = OperationsListViewModel(
            deps: deps,
            filter: .category(Rolyn.Category.uncategorizedId, scope: .exact)
        )
        await viewModel.start()
        XCTAssertEqual(
            titles(viewModel), ["uncategorized"],
            "the \"Uncategorized\" row opens the same transactions it is made of"
        )

        let restricted = OperationsListViewModel(deps: deps, restrictedTo: date(daysBefore: 1)...anchor)
        await restricted.start()
        XCTAssertTrue(
            restricted.filterOptions.map(\.id).contains(
                OperationsListViewModel.Filter
                    .category(Rolyn.Category.uncategorizedId, scope: .includingChildren).id
            ),
            "a period with uncategorised spending offers such a chip"
        )
    }

    // MARK: - Filter chips

    /// A restricted screen holds its whole period, so it can offer only the
    /// categories that period actually contains — a chip that can only ever say
    /// "nothing found" is a lie about the data.
    func testARestrictedScreenOnlyOffersFiltersItsPeriodCanSatisfy() async throws {
        let (deps, _, tree) = try await makeTree()
        let range = date(daysBefore: 1)...anchor

        let viewModel = OperationsListViewModel(
            deps: deps,
            filter: .category(tree.parent, scope: .exact),
            restrictedTo: range
        )
        await viewModel.start()

        let offered = Set(viewModel.filterOptions.map(\.id))
        XCTAssertTrue(
            offered.contains(OperationsListViewModel.Filter.category(tree.parent, scope: .exact).id),
            "the filter the screen opened with stays a visible chip"
        )
        XCTAssertFalse(
            offered.contains(
                OperationsListViewModel.Filter.category(tree.parent, scope: .includingChildren).id
            ),
            "one category is not shown as two chips at once"
        )
        XCTAssertFalse(
            offered.contains(
                OperationsListViewModel.Filter.category(tree.emptyChild, scope: .includingChildren).id
            ),
            "categories with no transactions in the period have nothing to filter"
        )

        let unrestricted = OperationsListViewModel(deps: deps)
        await unrestricted.start()

        XCTAssertTrue(
            unrestricted.filterOptions.map(\.id).contains(
                OperationsListViewModel.Filter.category(tree.emptyChild, scope: .includingChildren).id
            ),
            "with no limit the chips still come from the whole catalog"
        )
    }

    // MARK: - Applying a saved transaction (no full reload)

    /// Saving must not reset the paged window — the row appears in place and the
    /// scroll holds. Paging past it still reads the rest exactly once: no
    /// duplicate, no skipped row.
    func testApplyingASaveInsertsInPlaceAndKeepsPagingConsistent() async throws {
        let (deps, account) = try await makeDeps()
        for day in 0..<60 {
            try await deps.transactions.save(
                expense(100 + day, on: date(daysBefore: day), account: account, comment: "tx-\(day)")
            )
        }
        let viewModel = OperationsListViewModel(deps: deps)
        await viewModel.start()
        XCTAssertEqual(itemCount(viewModel), 50)

        let fresh = expense(9_999, on: anchor, account: account, comment: "fresh")
        try await deps.transactions.save(fresh)
        await viewModel.apply(saved: [fresh])

        XCTAssertEqual(itemCount(viewModel), 51, "the saved row appears without reloading the page")
        XCTAssertTrue(viewModel.hasMore, "an in-place insert does not end pagination")
        XCTAssertTrue(titles(viewModel).contains("fresh"))

        let oldest = try XCTUnwrap(lastItem(viewModel))
        await viewModel.loadMoreIfNeeded(currentItem: oldest)

        XCTAssertEqual(itemCount(viewModel), 61, "the remaining page loads once more, in full")
        XCTAssertEqual(Set(titles(viewModel)).count, 61, "no row is fetched twice")
    }

    /// A save dated older than the loaded window belongs to a page not yet read.
    /// Forcing it in would corrupt offset paging, so it is deferred and shows when
    /// the user scrolls to it — still exactly once.
    func testApplyingASaveOlderThanTheWindowDefersToPaging() async throws {
        let (deps, account) = try await makeDeps()
        for day in 0..<60 {
            try await deps.transactions.save(
                expense(100 + day, on: date(daysBefore: day), account: account, comment: "tx-\(day)")
            )
        }
        let viewModel = OperationsListViewModel(deps: deps)
        await viewModel.start()

        let buried = expense(9_999, on: date(daysBefore: 55), account: account, comment: "buried")
        try await deps.transactions.save(buried)
        await viewModel.apply(saved: [buried])

        XCTAssertFalse(titles(viewModel).contains("buried"), "a row below the window is not forced into it")
        XCTAssertEqual(itemCount(viewModel), 50)

        let oldest = try XCTUnwrap(lastItem(viewModel))
        await viewModel.loadMoreIfNeeded(currentItem: oldest)

        XCTAssertTrue(titles(viewModel).contains("buried"), "it appears once the page holding it loads")
        XCTAssertEqual(Set(titles(viewModel)).count, itemCount(viewModel), "and only once")
    }

    /// Editing a loaded row updates it in place: same count, new content, no jump.
    func testApplyingAnEditUpdatesTheRowInPlace() async throws {
        let (deps, account) = try await makeDeps()
        let original = expense(1_000, on: anchor, account: account, comment: "before")
        try await deps.transactions.save(original)
        try await deps.transactions.save(
            expense(2_000, on: date(daysBefore: 1), account: account, comment: "other")
        )
        let viewModel = OperationsListViewModel(deps: deps)
        await viewModel.start()
        XCTAssertEqual(itemCount(viewModel), 2)

        var edited = original
        edited.comment = "after"
        edited.money = Money(amountMinor: 1_500, currency: account.currency)
        try await deps.transactions.save(edited)
        await viewModel.apply(saved: [edited])

        XCTAssertEqual(itemCount(viewModel), 2, "an edit does not add a row")
        XCTAssertTrue(titles(viewModel).contains("after"))
        XCTAssertFalse(titles(viewModel).contains("before"))
    }

    // MARK: - Fixtures

    private struct CategoryTree {
        let parent: UUID
        let child: UUID
        let emptyChild: UUID
        let other: UUID
    }

    private func makeDeps() async throws -> (AppDependencies, Account) {
        let deps = AppDependencies(inMemory: true)
        try await deps.bootstrap()
        AppSettings.shared.homeShowsAllAccounts = true
        let accounts = try await deps.accounts.all()
        let account = try XCTUnwrap(accounts.first)
        return (deps, account)
    }

    /// Groceries ▸ {Market, Bakery} plus an unrelated Transport. Everything sits
    /// on the anchor day except Bakery's one transaction, a month back — so it is
    /// a category with real data that a period can still legitimately exclude.
    private func makeTree() async throws -> (AppDependencies, Account, CategoryTree) {
        let (deps, account) = try await makeDeps()
        let parent = category("Groceries", icon: "cart.fill")
        let child = category("Market", icon: "basket.fill", parentId: parent.id)
        let emptyChild = category("Bakery", icon: "birthday.cake.fill", parentId: parent.id)
        let other = category("Transport", icon: "bus.fill")
        for saved in [parent, child, emptyChild, other] {
            try await deps.categories.save(saved)
        }

        try await deps.transactions.save(expense(
            1_000, on: anchor, account: account, comment: "parent", categoryId: parent.id
        ))
        try await deps.transactions.save(expense(
            2_000, on: anchor, account: account,
            comment: "market", categoryId: parent.id, subcategoryId: child.id
        ))
        try await deps.transactions.save(expense(
            3_000, on: date(daysBefore: 30), account: account,
            comment: "sibling", categoryId: parent.id, subcategoryId: emptyChild.id
        ))
        try await deps.transactions.save(expense(
            4_000, on: anchor, account: account, comment: "transport", categoryId: other.id
        ))

        return (deps, account, CategoryTree(
            parent: parent.id, child: child.id, emptyChild: emptyChild.id, other: other.id
        ))
    }

    private func category(_ name: String, icon: String, parentId: UUID? = nil) -> Rolyn.Category {
        Rolyn.Category(
            id: UUID(), name: name, icon: icon, colorHex: 0xFFB830,
            parentId: parentId, sortOrder: 900, kind: .expense
        )
    }

    private func expense(
        _ minor: Int,
        on date: Date,
        account: Account,
        comment: String,
        categoryId: UUID? = nil,
        subcategoryId: UUID? = nil
    ) -> Transaction {
        Transaction(
            id: UUID(),
            money: Money(amountMinor: minor, currency: account.currency),
            kind: .expense,
            date: date,
            accountId: account.id,
            categoryId: categoryId,
            subcategoryId: subcategoryId,
            comment: comment,
            needsReview: false,
            recurringRuleId: nil
        )
    }

    private func date(daysBefore days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -days, to: anchor) ?? anchor
    }

    private func itemCount(_ viewModel: OperationsListViewModel) -> Int {
        viewModel.sections.reduce(0) { $0 + $1.items.count }
    }

    private func titles(_ viewModel: OperationsListViewModel) -> [String] {
        viewModel.sections.flatMap(\.items).map(\.title)
    }

    private func lastItem(_ viewModel: OperationsListViewModel) -> OperationsListViewModel.Item? {
        viewModel.sections.last?.items.last
    }

    private static func monthTitle(of date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "LLLL yyyy"
        return formatter.string(from: date)
    }
}
