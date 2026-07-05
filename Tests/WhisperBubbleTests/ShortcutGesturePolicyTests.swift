import XCTest
@testable import WhisperBubble

final class ShortcutGesturePolicyTests: XCTestCase {
    func testPressWithoutRecentReleaseStartsPushToTalk() {
        let now = Date(timeIntervalSince1970: 100)

        XCTAssertEqual(
            ShortcutGesturePolicy.pressIntent(now: now, lastReleaseAt: nil),
            .pushToTalk
        )
    }

    func testPressInsideDoubleTapWindowBecomesCandidate() {
        let now = Date(timeIntervalSince1970: 100)

        XCTAssertEqual(
            ShortcutGesturePolicy.pressIntent(
                now: now,
                lastReleaseAt: now.addingTimeInterval(-0.34)
            ),
            .doubleTapCandidate
        )
    }

    func testPressOutsideDoubleTapWindowStartsPushToTalk() {
        let now = Date(timeIntervalSince1970: 100)

        XCTAssertEqual(
            ShortcutGesturePolicy.pressIntent(
                now: now,
                lastReleaseAt: now.addingTimeInterval(-0.36)
            ),
            .pushToTalk
        )
    }
}
