import XCTest
@testable import Rolyn

final class CSVEncodingTests: XCTestCase {
    func testExplicitCyrillicEncodingPreservesRussianHeadersAndCommentDuringImport() throws {
        let source = "Дата;Сумма;Комментарий\n09.10.2026;-12,50;Кафе у дома"
        let data = try XCTUnwrap(source.data(using: .windowsCP1251))

        let decoded = try CSVTextDecoder.decode(data, encoding: .windowsCP1251)
        let plan = try TransactionImporter.parse(csv: decoded)

        XCTAssertEqual(decoded, source)
        XCTAssertEqual(CSVParser.rows(from: decoded).first, ["Дата", "Сумма", "Комментарий"])
        XCTAssertEqual(plan.rows.count, 1)
        XCTAssertEqual(plan.rows.first?.money.amountMinor, 12_50)
        XCTAssertEqual(plan.rows.first?.comment, "Кафе у дома")
    }

    func testAutomaticAndExplicitCentralEuropeanEncodingPreservePolishImport() throws {
        let source = "Data;Kwota;Opis\n09.10.2026;-12,50;Żółć – zakupy spożywcze"
        let data = try XCTUnwrap(source.data(using: .windowsCP1250))

        for encoding in [CSVTextDecoder.Encoding.automatic, .windowsCP1250] {
            let decoded = try CSVTextDecoder.decode(data, encoding: encoding)
            let plan = try TransactionImporter.parse(csv: decoded)
            XCTAssertEqual(decoded, source)
            XCTAssertEqual(plan.rows.count, 1)
            XCTAssertEqual(plan.rows.first?.money.amountMinor, 12_50)
            XCTAssertEqual(plan.rows.first?.comment, "Żółć – zakupy spożywcze")
        }
    }

    func testAutomaticAndExplicitWesternEuropeanEncodingPreserveExistingImport() throws {
        let source = "Date;Amount;Description\n2026-10-09;-12.50;Café René"
        let data = try XCTUnwrap(source.data(using: .windowsCP1252))

        for encoding in [CSVTextDecoder.Encoding.automatic, .windowsCP1252] {
            let decoded = try CSVTextDecoder.decode(data, encoding: encoding)
            let plan = try TransactionImporter.parse(csv: decoded)
            XCTAssertEqual(decoded, source)
            XCTAssertEqual(plan.rows.first?.comment, "Café René")
        }
    }

    func testUnicodeSignaturesOverrideSelectedLegacyEncodingAndPreserveImports() throws {
        let source = "Date;Amount;Description\n2026-10-09;-12.50;Кафе Żółć 🛒"
        let formats: [(String.Encoding, [UInt8])] = [
            (.utf8, [0xEF, 0xBB, 0xBF]),
            (.utf16LittleEndian, [0xFF, 0xFE]),
            (.utf16BigEndian, [0xFE, 0xFF]),
            (.utf32LittleEndian, [0xFF, 0xFE, 0x00, 0x00]),
            (.utf32BigEndian, [0x00, 0x00, 0xFE, 0xFF]),
        ]
        for (stringEncoding, mark) in formats {
            let data = Data(mark) + (try XCTUnwrap(source.data(using: stringEncoding)))
            for encoding in [CSVTextDecoder.Encoding.automatic, .windowsCP1251] {
                let decoded = try CSVTextDecoder.decode(data, encoding: encoding)
                XCTAssertEqual(decoded, source)
                let plan = try TransactionImporter.parse(csv: decoded)
                XCTAssertEqual(plan.rows.first?.comment, "Кафе Żółć 🛒")
            }
        }
    }

    func testBinaryControlsAreRejectedWithAReadableError() {
        for data in [Data([0, 1, 2, 3]), Data("Date,Amount\n2026-10-09,10\u{0}".utf8)] {
            for encoding in [CSVTextDecoder.Encoding.automatic, .utf8, .windowsCP1251] {
                XCTAssertThrowsError(try CSVTextDecoder.decode(data, encoding: encoding)) {
                    XCTAssertEqual($0 as? CSVTextDecodingError, .binaryData)
                    XCTAssertTrue($0.localizedDescription.contains("binary data"))
                }
            }
        }
    }

    func testMalformedUnicodeSignaturesCannotFallBackToLegacyTextOrLoseTrailingBytes() {
        let malformed: [Data] = [
            Data([0xEF, 0xBB, 0xBF, 0xFF]),
            Data([0xFF, 0xFE, 0x41]),
            Data([0xFE, 0xFF, 0x00]),
            Data([0xFF, 0xFE, 0x00, 0x00, 0x41, 0x00, 0x00]),
            Data([0x00, 0x00, 0xFE, 0xFF, 0x00, 0x00, 0x41]),
            Data([0xFF, 0xFE, 0x00, 0xD8]),
        ]
        for data in malformed {
            XCTAssertThrowsError(try CSVTextDecoder.decode(data, encoding: .windowsCP1252)) {
                XCTAssertEqual($0 as? CSVTextDecodingError, .invalidEncoding)
            }
        }
    }

    func testExplicitUTF8RejectsInvalidBytesInsteadOfGuessingAnotherEncoding() throws {
        let data = try XCTUnwrap("Café".data(using: .windowsCP1252))
        XCTAssertThrowsError(try CSVTextDecoder.decode(data, encoding: .utf8)) {
            XCTAssertEqual($0 as? CSVTextDecodingError, .invalidEncoding)
        }
    }
}
