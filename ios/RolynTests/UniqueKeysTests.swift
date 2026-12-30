import XCTest
@testable import Rolyn

final class UniqueKeysTests: XCTestCase {
    private struct Row: Identifiable, Equatable {
        var id: Int
        var tag: String
    }

    func testFirstKeepsOrderAndDropsLaterCopies() {
        let rows = [Row(id: 1, tag: "a"), Row(id: 2, tag: "b"), Row(id: 1, tag: "c")]
        XCTAssertEqual(UniqueID.first(rows), [Row(id: 1, tag: "a"), Row(id: 2, tag: "b")])
    }

    func testDictionaryFirstDoesNotTrapOnARepeatedId() {
        let rows = [Row(id: 1, tag: "a"), Row(id: 1, tag: "c")]
        XCTAssertEqual(Dictionary(first: rows)[1]?.tag, "a")
    }
}
