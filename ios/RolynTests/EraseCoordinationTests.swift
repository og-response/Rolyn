import XCTest
@testable import Rolyn

@MainActor
final class EraseCoordinationTests: XCTestCase {
    func testEraseWaitsForAnImportAlreadyUnderWay() async throws {
        let deps = AppDependencies(inMemory: true)
        _ = try await deps.bootstrap()
        XCTAssertTrue(deps.beginQuickImport())

        var erased = false
        let erase = Task { try await deps.eraseAllData(); erased = true }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(erased)
        XCTAssertTrue(deps.isErasing)
        XCTAssertFalse(deps.beginQuickImport())

        deps.endQuickImport()
        try await erase.value
        XCTAssertTrue(erased)
        XCTAssertTrue(deps.beginQuickImport())
        deps.endQuickImport()
    }
}
