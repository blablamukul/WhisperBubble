import XCTest
@testable import WhisperBubble

final class TranscriptionCompletionFallbackTests: XCTestCase {
    func testShortUtterancesUseMinimumDelay() {
        XCTAssertEqual(
            TranscriptionCompletionFallback.timeout(forAudioDuration: 4),
            3.5,
            accuracy: 0.001
        )
    }

    func testLongUtterancesScaleWithDuration() {
        XCTAssertEqual(
            TranscriptionCompletionFallback.timeout(forAudioDuration: 60),
            9,
            accuracy: 0.001
        )
    }

    func testVeryLongUtterancesAreCapped() {
        XCTAssertEqual(
            TranscriptionCompletionFallback.timeout(forAudioDuration: 120),
            12,
            accuracy: 0.001
        )
    }
}
