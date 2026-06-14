import XCTest
@testable import WhisperBubble

final class DictationCommandParserTests: XCTestCase {
    func testConfiguredCommandWordReplacesEnd() {
        let result = DictationCommandParser.parse(
            "hello there bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "hello there")
        XCTAssertEqual(result.action, .insert)
        XCTAssertTrue(result.usedCommand)
    }

    func testEnterUsesConfiguredCommandWord() {
        let result = DictationCommandParser.parse(
            "hello there enter bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "hello there")
        XCTAssertEqual(result.action, .insertAndSubmit)
    }

    func testSelectionRewriteIntentDoesNotRequireMenuMode() {
        let result = DictationCommandParser.parse(
            "make this warmer and sweeter",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "make this warmer and sweeter")
        XCTAssertTrue(result.wantsSelectionRewrite)
    }

    func testSelectionRewriteCanUseCommandWordWithoutMenuMode() {
        let result = DictationCommandParser.parse(
            "make this warmer and sweeter bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "make this warmer and sweeter")
        XCTAssertTrue(result.wantsSelectionRewrite)
    }

    func testAndIsNotTreatedAsCommandTerminator() {
        let result = DictationCommandParser.parse(
            "hello there and",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "hello there and")
        XCTAssertFalse(result.usedCommand)
    }

    func testRewriteSuffixRequestsMode() {
        let result = DictationCommandParser.parse(
            "tell him friday works email bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "tell him friday works")
        XCTAssertEqual(result.requestedMode, .emailReply)
    }

    func testCopyCommandDoesNotRequestSelectionRewrite() {
        let result = DictationCommandParser.parse(
            "hello there copy bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "hello there")
        XCTAssertEqual(result.action, .copyOnly)
        XCTAssertFalse(result.wantsSelectionRewrite)
        XCTAssertNil(result.requestedMode)
    }
}
