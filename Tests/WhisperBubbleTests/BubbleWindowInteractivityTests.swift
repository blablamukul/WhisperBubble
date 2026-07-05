import XCTest
@testable import WhisperBubble

final class BubbleWindowInteractivityTests: XCTestCase {
    func testEditingAndApprovalModesActivateAndAcceptMouseEvents() {
        for mode in [BubbleMode.editing, .awaitingApproval, .resultCard, .askAnswer] {
            let policy = BubbleWindowInteractivity.policy(for: mode)

            XCTAssertTrue(policy.acceptsMouseEvents, "\(mode) should accept pointer input")
            XCTAssertTrue(policy.activatesApp, "\(mode) should activate for keyboard focus")
        }
    }

    func testComputerUseStatusModesAreClickableWithoutActivation() {
        for mode in [BubbleMode.observingApp, .planningApp, .actingApp, .controllingApp] {
            let policy = BubbleWindowInteractivity.policy(for: mode)

            XCTAssertTrue(policy.acceptsMouseEvents, "\(mode) should keep Stop clickable")
            XCTAssertFalse(policy.activatesApp, "\(mode) must not steal focus from the controlled app")
        }
    }

    func testPassiveModesIgnoreMouseEventsAndDoNotActivate() {
        for mode in [
            BubbleMode.idle,
            .preparing,
            .listening,
            .finishing,
            .askThinking,
            .inserted,
            .copied
        ] {
            let policy = BubbleWindowInteractivity.policy(for: mode)

            XCTAssertFalse(policy.acceptsMouseEvents, "\(mode) should not intercept app clicks")
            XCTAssertFalse(policy.activatesApp, "\(mode) should not activate the app")
        }
    }

    func testFailureModeCanDismissWithoutActivation() {
        let policy = BubbleWindowInteractivity.policy(for: .failed("No proxy"))

        XCTAssertTrue(policy.acceptsMouseEvents)
        XCTAssertFalse(policy.activatesApp)
    }
}
