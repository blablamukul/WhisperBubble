import XCTest
@testable import WhisperBubble

final class TranscriptScriptRepairTests: XCTestCase {
    func testRepairsOnlyEnglishTranscriptsWithDevanagariCharacters() {
        XCTAssertTrue(
            TranscriptScriptRepair.shouldRepair(
                "विस्पर बबल मैनुअल मैट्रिक्स",
                languageCode: "en"
            )
        )
        XCTAssertTrue(
            TranscriptScriptRepair.shouldRepair(
                "व्हाट is latency",
                languageCode: "en-US"
            )
        )
        XCTAssertFalse(
            TranscriptScriptRepair.shouldRepair(
                "What is latency",
                languageCode: "en"
            )
        )
        XCTAssertFalse(
            TranscriptScriptRepair.shouldRepair(
                "विस्पर बबल मैनुअल मैट्रिक्स",
                languageCode: "hi"
            )
        )
        XCTAssertFalse(
            TranscriptScriptRepair.shouldRepair(
                "विस्पर बबल मैनुअल मैट्रिक्स",
                languageCode: nil
            )
        )
    }
}
