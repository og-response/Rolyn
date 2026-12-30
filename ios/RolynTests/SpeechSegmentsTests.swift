import CoreMedia
import XCTest
@testable import Rolyn

final class SpeechSegmentsTests: XCTestCase {
    func testResultThatIsNeverMarkedFinalIsKept() {
        var segments = SpeechSegments()
        segments.add(["Obiad"], range: range(0, 1), isFinal: false)
        segments.add(["Obiad 35 zł", "Obiad 35"], range: range(0, 2), isFinal: false)
        XCTAssertEqual(segments.choices, [["Obiad 35 zł", "Obiad 35"]])
    }

    func testFinalResultReplacesItsDraftAndKeepsEarlierOnes() {
        var segments = SpeechSegments()
        segments.add(["Coffee 12"], range: range(0, 2), isFinal: true)
        segments.add(["taxi"], range: range(2, 3), isFinal: false)
        segments.add(["taxi 20"], range: range(2, 4), isFinal: true)
        XCTAssertEqual(segments.choices, [["Coffee 12"], ["taxi 20"]])
    }

    private func range(_ start: Double, _ end: Double) -> CMTimeRange {
        CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 1_000), end: CMTime(seconds: end, preferredTimescale: 1_000))
    }
}
