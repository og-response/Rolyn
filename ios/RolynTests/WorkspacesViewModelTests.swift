import XCTest
@testable import Rolyn

@MainActor
final class WorkspacesViewModelTests: XCTestCase {
    private var savedWorkspaceID: UUID?
    private var savedAccountID: UUID?
    private var savedShowsAll = false

    override func setUp() async throws {
        try await super.setUp()
        savedWorkspaceID = AppSettings.shared.selectedWorkspaceId
        savedAccountID = AppSettings.shared.selectedAccountId
        savedShowsAll = AppSettings.shared.homeShowsAllAccounts
        AppSettings.shared.selectedWorkspaceId = nil
        AppSettings.shared.selectedAccountId = nil
        AppSettings.shared.homeShowsAllAccounts = true
    }

    override func tearDown() async throws {
        AppSettings.shared.selectedWorkspaceId = savedWorkspaceID
        AppSettings.shared.selectedAccountId = savedAccountID
        AppSettings.shared.homeShowsAllAccounts = savedShowsAll
        try await super.tearDown()
    }

    func testSavingNewWorkspaceSelectsItsOwnCashAccountForFutureEntries() async throws {
        let deps = AppDependencies(inMemory: true)
        let model = WorkspacesViewModel(deps: deps)
        await model.load()
        var workspace = model.makeDraft()
        workspace.name = "Household"
        try await model.save(workspace)

        XCTAssertEqual(AppSettings.shared.selectedWorkspaceId, workspace.id)
        XCTAssertEqual(model.rows.first(where: { $0.id == workspace.id })?.isSelected, true)
        let entry = try await deps.transactionEntryData()
        XCTAssertEqual(entry.accounts.count, 1)
        XCTAssertEqual(entry.accounts.first?.name, "Cash")
        XCTAssertEqual(entry.accounts.first?.workspaceId, workspace.id)
    }

    func testSwitchReplacesCachedPersonalEntryAccounts() async throws {
        let deps = AppDependencies(inMemory: true)
        let model = WorkspacesViewModel(deps: deps)
        await model.load()
        let personalEntry = try await deps.transactionEntryData()
        let oldAccount = try XCTUnwrap(personalEntry.accounts.first)
        AppSettings.shared.selectedAccountId = oldAccount.id
        let household = Workspace(id: UUID(), name: "Together", sortOrder: 1)
        try await deps.workspaces.save(household)
        await model.load()

        await model.select(id: household.id)
        let householdEntry = try await deps.transactionEntryData()
        XCTAssertNil(AppSettings.shared.selectedAccountId)
        XCTAssertFalse(householdEntry.accounts.contains { $0.id == oldAccount.id })
        XCTAssertTrue(householdEntry.accounts.allSatisfy { $0.workspaceId == household.id })
        XCTAssertEqual(model.rows.filter(\.isSelected).map(\.id), [household.id])
    }

    func testSaveFailureIsThrownWhileEditingStateAndSelectionRemain() async throws {
        let deps = AppDependencies(inMemory: true)
        let store = try await deps.bootstrap()
        let model = WorkspacesViewModel(deps: deps)
        await model.load()
        let personal = try XCTUnwrap(model.rows.first)
        model.startEdit(id: personal.id)
        var edited = try XCTUnwrap(model.editing)
        edited.name = "Unsaved name"
        let sharedID = UUID()
        let descriptor = SharedWorkspaceDescriptor(
            id: sharedID, zoneName: "RolynShared-\(sharedID)", ownerName: "owner", isOwner: true,
            timeZone: "UTC", accountName: "owner", sourceID: personal.id
        )
        _ = try await store.beginSharedMigration(descriptor, sourceID: personal.id)

        do {
            try await model.save(edited)
            XCTFail("A workspace frozen for sharing must fail to save")
        } catch WorkspaceSharingError.migrationInProgress {}
        XCTAssertTrue(model.showForm)
        XCTAssertEqual(model.editing?.id, edited.id)
        XCTAssertEqual(AppSettings.shared.selectedWorkspaceId, personal.id)
        XCTAssertEqual(model.rows.first?.name, personal.name)
    }

    func testEditingAnUnavailableWorkspaceDoesNotOpenAnEmptyCreateForm() async throws {
        let model = WorkspacesViewModel(deps: AppDependencies(inMemory: true))
        await model.load()
        model.startEdit(id: UUID())
        XCTAssertFalse(model.showForm)
        XCTAssertNil(model.editing)
    }

    func testCreateDraftIdentitySurvivesWorkspaceReloadWhileFormIsOpen() async throws {
        let model = WorkspacesViewModel(deps: AppDependencies(inMemory: true))
        await model.load()
        XCTAssertTrue(model.startCreate())
        let id = model.makeDraft().id
        await model.load()
        XCTAssertEqual(model.makeDraft().id, id,
                       "A view refresh while saving must not turn a retry into a second workspace")
        XCTAssertTrue(model.showForm)
    }

    func testPreparedWorkspaceDoesNotClaimAnInvitationWasAccepted() {
        let presentation = WorkspacesViewModel.sharingPresentation(
            descriptor: descriptor(), collaboration: WorkspaceCollaboration(
                acceptedMembers: 0, pendingMembers: 0, workspaceName: "Household", isOwner: true
            )
        )
        XCTAssertEqual(presentation.role, "Shared · Owner")
        XCTAssertEqual(presentation.status, "No one invited yet")
        let unloaded = WorkspacesViewModel.sharingPresentation(descriptor: descriptor(), collaboration: nil)
        XCTAssertEqual(unloaded.status, "Participants not loaded")
    }

    func testPendingInvitationsAreSeparateFromPeopleWithAccess() {
        let pendingOnly = WorkspacesViewModel.sharingPresentation(
            descriptor: descriptor(), collaboration: WorkspaceCollaboration(
                acceptedMembers: 0, pendingMembers: 2, workspaceName: "Household", isOwner: true
            )
        )
        XCTAssertEqual(pendingOnly.status, "2 invitations pending")
        let mixed = WorkspacesViewModel.sharingPresentation(
            descriptor: descriptor(), collaboration: WorkspaceCollaboration(
                acceptedMembers: 1, pendingMembers: 2, workspaceName: "Household", isOwner: true
            )
        )
        XCTAssertEqual(mixed.status, "2 people · 2 pending")
    }

    func testGuestCannotBePresentedAsWorkspaceOwner() {
        let presentation = WorkspacesViewModel.sharingPresentation(
            descriptor: descriptor(isOwner: false), collaboration: WorkspaceCollaboration(
                acceptedMembers: 1, pendingMembers: 0, workspaceName: "Household", isOwner: false
            )
        )
        XCTAssertEqual(presentation.role, "Shared · Member")
        XCTAssertEqual(presentation.action, "View participants")
        XCTAssertEqual(presentation.status, "2 people")
    }

    private func descriptor(isOwner: Bool = true) -> SharedWorkspaceDescriptor {
        let id = UUID()
        return SharedWorkspaceDescriptor(id: id, zoneName: "RolynShared-\(id)", ownerName: "owner",
                                         isOwner: isOwner, timeZone: "UTC", accountName: "owner", ready: true)
    }
}
