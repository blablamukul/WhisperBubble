import XCTest
@testable import WhisperBubble

@MainActor
final class FailureMessageTests: XCTestCase {
    func testURLErrorDomainDoesNotLeakToFailureBubble() {
        let message = WhisperBubbleModel.friendlyErrorMessage(
            "Error Domain=NSURLErrorDomain Code=-1004 \"Could not connect to the server.\""
        )

        XCTAssertEqual(message, "Realtime proxy is offline. Start it and try again.")
        XCTAssertFalse(message.localizedCaseInsensitiveContains("NSURLErrorDomain"))
    }

    func testNetworkUnavailableMessageIsActionable() {
        let message = WhisperBubbleModel.friendlyErrorMessage(
            "The Internet connection appears to be offline. Not connected to the Internet."
        )

        XCTAssertEqual(message, "Network is unavailable. Check your connection and Codex proxy.")
    }

    func testTimeoutMessageMentionsProxyRetryPath() {
        XCTAssertEqual(
            WhisperBubbleModel.friendlyErrorMessage("The request timed out."),
            "Connection timed out. Check the Codex proxy and try again."
        )
    }

    func testPermissionAndMicrophoneMessagesStayHumanReadable() {
        XCTAssertEqual(
            WhisperBubbleModel.friendlyErrorMessage("Accessibility API is not trusted."),
            "Accessibility permission is needed."
        )
        XCTAssertEqual(
            WhisperBubbleModel.friendlyErrorMessage("No input device found."),
            "No microphone is available."
        )
    }
}
