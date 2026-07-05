import XCTest
@testable import WhisperBubble

final class TextInsertionPlannerTests: XCTestCase {
    func testPrefersAccessibilityValueThenPasteboardWhenAXIsAvailable() {
        XCTAssertEqual(
            TextInsertionPlanner.strategies(
                canUseAccessibilityValue: true,
                secureEventInputEnabled: false
            ),
            [.accessibilityValue, .pasteboard]
        )
    }

    func testUsesPasteboardWhenAXValueIsUnavailableAndSecureInputIsOff() {
        XCTAssertEqual(
            TextInsertionPlanner.strategies(
                canUseAccessibilityValue: false,
                secureEventInputEnabled: false
            ),
            [.pasteboard]
        )
    }

    func testSecureInputAllowsOnlyDirectAccessibilityValue() {
        XCTAssertEqual(
            TextInsertionPlanner.strategies(
                canUseAccessibilityValue: true,
                secureEventInputEnabled: true
            ),
            [.accessibilityValue]
        )
    }

    func testSecureInputWithNoDirectAXFallsBackToCopyOnly() {
        XCTAssertTrue(
            TextInsertionPlanner.strategies(
                canUseAccessibilityValue: false,
                secureEventInputEnabled: true
            ).isEmpty
        )
    }
}
