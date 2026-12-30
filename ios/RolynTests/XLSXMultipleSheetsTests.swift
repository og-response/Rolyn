import XCTest
@testable import Rolyn

final class XLSXMultipleSheetsTests: XCTestCase {
    private let fixture = "UEsDBBQAAAAIAGqESV0MXWnjjAAAALwAAAAYAAAAeGwvd29ya3NoZWV0cy9zaGVldDEueG1sTY5LDsIwDESvEuUAuGXBAqWRkLhBT2AFQyPyk2O1HB+3C8TC1viNZmS3VX73hUjMJ6fSJ7uItCtADwtl7KfaqKjzrJxR9OQX9MaEjyOUE5yH4QIZY7HeHeyOgt5x3QxPdlQadnEbrZHJxpJioVlYeezeiZ8FhTIVMaGuxA7EO9gtCDpao/uvF34P+y9QSwMEFAAAAAgAaoRJXQTwCPfNAAAAbAIAABgAAAB4bC93b3Jrc2hlZXRzL3NoZWV0Mi54bWydktGKwjAQRX+l5L1Om0oRSQPa/QO/INSpLTZJSUb08zfKUhbp+OBb5s494TyMuvtwjQMiZQ87udiIgWjeA8RuQGvixs/o0qb3wRpKY7hAnAOa8wuyE8iiqMGa0QmtXtmPIaNV8PcsNKJMafd8HEqRUSNGN40OTxRSPkatSKc6KiCt4DlD99c/cv2D9TdHK0TLEa23Ft8RSIKLpVwsJfOHLGSdF3Ve7tZcOSov5abarrlyROv7HvGDarWoVl+pchSvyhG8Kvy7A1gOTP8CUEsDBBQAAAAIAGqESV0Tgo9SvAAAAMEBAAAYAAAAeGwvd29ya3NoZWV0cy9zaGVldDMueG1sdZHRCoMgFIZfJbyvU27EGCa09gZ7AmmnFUsNPaM9/ixGjJF3nt//k4+jmK17+h6Rkrceja9YTzSdAXzbo1Y+sxOacNNZpxWF0T3ATw7VfYX0CDzPS9BqMEyKNbsqUlI4OyeuYkVI2+VQFyyhig1mHAzeyIV88FKQDHUUQFLAMkP77V9i/Vrbl6EdookRjdUa/xEIgpsl3yx55A2e8zLNy7Q47bnGqLTg2eG45xojGtt1iHuq8LNc2H5NfgBQSwECFAMUAAAACABqhEldDF1p44wAAAC8AAAAGAAAAAAAAAAAAAAAgAEAAAAAeGwvd29ya3NoZWV0cy9zaGVldDEueG1sUEsBAhQDFAAAAAgAaoRJXQTwCPfNAAAAbAIAABgAAAAAAAAAAAAAAIABwgAAAHhsL3dvcmtzaGVldHMvc2hlZXQyLnhtbFBLAQIUAxQAAAAIAGqESV0Tgo9SvAAAAMEBAAAYAAAAAAAAAAAAAACAAcUBAAB4bC93b3Jrc2hlZXRzL3NoZWV0My54bWxQSwUGAAAAAAMAAwDSAAAAtwIAAAAA"

    func testWorkbookReadsTransactionSheetsAfterTheCoverAndPreservesRepeatedPayments() throws {
        let data = try XCTUnwrap(Data(base64Encoded: fixture))
        let plan = try XLSXTransactionImporter.parse(data: data)
        XCTAssertEqual(plan.rows.count, 3)
        XCTAssertTrue(plan.problems.isEmpty)
        XCTAssertEqual(Set(plan.rows.map(\.importKey)).count, 3)
        XCTAssertEqual(plan.rows.map { $0.money.amountMinor }, [1234, 1234, 1234])
        guard case .transactions(let renamed) = try ImportDocument.parse(data: data, fileName: "renamed.dat") else {
            return XCTFail("Workbook contents must determine the format")
        }
        XCTAssertEqual(renamed.rows, plan.rows)
    }

    func testCombinedWorksheetsRespectTheResourceLimits() throws {
        let data = try XCTUnwrap(Data(base64Encoded: fixture))
        XCTAssertThrowsError(try XLSXTransactionImporter.parse(data: data, limits: .init(maxWorksheetRows: 4))) {
            XCTAssertEqual($0 as? ImportResourceError,
                           .limitExceeded("The XLSX worksheets contain too many rows or cells in total."))
        }
    }

    func testApplyingAndReapplyingTheWorkbookKeepsAllThreePayments() async throws {
        let data = try XCTUnwrap(Data(base64Encoded: fixture))
        let store = RolynStore(modelContainer: try DataStack.makeContainer(inMemory: true))
        try await store.seedIfNeeded()
        let raw = try XLSXTransactionImporter.parse(data: data)
        let first = try await store.apply(plan: store.resolve(plan: raw))
        XCTAssertEqual(first.imported, 3)
        let second = try await store.apply(plan: store.resolve(plan: raw))
        XCTAssertEqual(second.imported, 0)
        XCTAssertEqual(second.skippedDuplicates, 3)
    }
}
