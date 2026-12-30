import XCTest
@testable import Rolyn

/// What each lazily-built thing costs the first time it is touched. These are
/// the hitches a user feels on the first keystroke, the first chart, the first
/// date in a list — the numbers here are the argument for warming them after
/// the first frame rather than on the interaction.
@MainActor
final class WarmupCostTests: XCTestCase {

    private func cost(_ label: String, _ body: () -> Void) -> Double {
        let start = ContinuousClock.now
        body()
        let elapsed = ContinuousClock.now - start
        let ms = Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
        print(String(format: "WARMUP %@: %.2f ms", label, ms))
        return ms
    }

    /// Deliberately not "cold is slower than warm": the table is a process-wide
    /// `static let`, so whichever test runs first pays for it and the ordering
    /// cannot be asserted. What matters is the state the app ships in — warmed
    /// at launch, a lookup costs a fraction of a frame.
    func testKeywordTableIsCheapOnceWarmed() {
        EmojiKeywordIndex.warmUp()
        let warmKeywords = cost("emoji keyword table, warmed") {
            _ = EmojiKeywordIndex.emoji(for: "rent")
        }

        XCTAssertLessThan(warmKeywords, 4, "a warmed table should answer immediately")
    }

    func testFormatterCostsAreOneOff() {
        let coldDate = cost("date formatters, cold") {
            _ = Formatters.shortDate(Date())
            _ = Formatters.dayNumber(Date())
        }
        let warmDate = cost("date formatters, warm") {
            _ = Formatters.shortDate(Date())
            _ = Formatters.dayNumber(Date())
        }

        let coldMoney = cost("money formatter EUR, cold") {
            _ = Formatters.money(minor: 1_00, currency: .eur)
        }
        let warmMoney = cost("money formatter EUR, warm") {
            _ = Formatters.money(minor: 2_00, currency: .eur)
        }

        XCTAssertLessThanOrEqual(warmDate, coldDate + 0.5)
        XCTAssertLessThanOrEqual(warmMoney, coldMoney + 0.5)
    }
}
