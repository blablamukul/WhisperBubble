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

    func testNavigationURLRejectsNonURLAction() {
        let url = ComputerUseLocalShortcut.navigationURL(from: "open the settings dropdown")

        XCTAssertNil(url)
    }
}
