import XCTest
@testable import WhisperBubble

final class ComputerUseLocalShortcutTests: XCTestCase {
    func testNavigationURLAddsHTTPSForBareDomain() {
        let url = ComputerUseLocalShortcut.navigationURL(from: "go to apple.com")

        XCTAssertEqual(url?.absoluteString, "https://apple.com")
    }

    func testNavigationURLAcceptsSpokenDot() {
        let url = ComputerUseLocalShortcut.navigationURL(from: "open apple dot com")

        XCTAssertEqual(url?.absoluteString, "https://apple.com")
    }

    func testNavigationURLAcceptsMultiPartSpokenDotDomain() {
        let url = ComputerUseLocalShortcut.navigationURL(from: "open docs dot google dot com")

        XCTAssertEqual(url?.absoluteString, "https://docs.google.com")
    }

    func testNavigationURLRejectsNonURLAction() {
        let url = ComputerUseLocalShortcut.navigationURL(from: "open the settings dropdown")

        XCTAssertNil(url)
    }

    func testNavigationURLRejectsOpenCommandWithFollowUpInstruction() {
        let url = ComputerUseLocalShortcut.navigationURL(
            from: "open google docs and write an essay on ChatGPT versus Claude. Use bold text and use tables if possible"
        )

        XCTAssertNil(url)
    }
}
