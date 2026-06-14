import XCTest
@testable import WhisperBubble

final class BubbleLayoutTests: XCTestCase {
    func testCompactBubbleForShortTranscript() {
        let metrics = BubbleLayout.metrics(transcript: "short note", mode: .listening)

        XCTAssertEqual(metrics.size, CGSize(width: 252, height: 58))
        XCTAssertEqual(metrics.previewLineLimit, 1)
    }

    func testBubbleExpandsForLongerTranscript() {
        let metrics = BubbleLayout.metrics(
            transcript: String(repeating: "a", count: 90),
            mode: .listening
        )

        XCTAssertEqual(metrics.size, CGSize(width: 252, height: 78))
        XCTAssertEqual(metrics.previewLineLimit, 2)
    }

    func testBubbleCapsAtFourPreviewLines() {
        let metrics = BubbleLayout.metrics(
            transcript: String(repeating: "a", count: 260),
            mode: .listening
        )

        XCTAssertEqual(metrics.size, CGSize(width: 252, height: 124))
        XCTAssertEqual(metrics.previewLineLimit, 4)
    }

    func testExpandedBubbleKeepsWidthStable() {
        let compact = BubbleLayout.metrics(transcript: "short", mode: .listening)
        let expanded = BubbleLayout.metrics(
            transcript: String(repeating: "a", count: 200),
            mode: .listening
        )

        XCTAssertEqual(compact.size.width, expanded.size.width)
    }

    func testEditingBubbleUsesReviewSize() {
        let metrics = BubbleLayout.metrics(transcript: "editable text", mode: .editing)

        XCTAssertEqual(metrics.size, CGSize(width: 430, height: 176))
        XCTAssertEqual(metrics.cornerRadius, 26)
    }
}
