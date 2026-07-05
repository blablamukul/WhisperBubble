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
        XCTAssertEqual(result.requestedMode, .rewriteSelection)
        XCTAssertTrue(result.wantsSelectionRewrite)
    }

    func testSelectionRewriteCanUseCommandWordWithoutMenuMode() {
        let result = DictationCommandParser.parse(
            "make this warmer and sweeter bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "make this warmer and sweeter")
        XCTAssertEqual(result.requestedMode, .rewriteSelection)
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

    func testTabCommandInsertsAndAdvancesField() {
        let result = DictationCommandParser.parse(
            "John Smith tab bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "John Smith")
        XCTAssertEqual(result.action, .insertAndAdvanceField)
    }

    func testNextCommandCanAdvanceWithoutText() {
        let result = DictationCommandParser.parse(
            "next bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "")
        XCTAssertEqual(result.action, .insertAndAdvanceField)
    }

    func testPreviousFieldCommandMovesBackward() {
        let result = DictationCommandParser.parse(
            "previous field bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "")
        XCTAssertEqual(result.action, .moveToPreviousField)
    }

    func testClearFieldCommandClearsFocusedField() {
        let result = DictationCommandParser.parse(
            "clear field bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "")
        XCTAssertEqual(result.action, .clearField)
    }

    func testRevisionCommandTargetsLastInsert() {
        let result = DictationCommandParser.parse(
            "make that shorter bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "make that shorter")
        XCTAssertTrue(result.wantsLastInsertRevision)
        XCTAssertTrue(result.allowsLastInsertRevisionFallback)
    }

    func testRevisionIntentRequiresCommandWord() {
        let result = DictationCommandParser.parse(
            "make that shorter",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertFalse(result.wantsLastInsertRevision)
    }

    func testPlainCommandWordCanFallbackToLLMRevisionPlanner() {
        let result = DictationCommandParser.parse(
            "Could you please summarize the feature we pushed yesterday bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "Could you please summarize the feature we pushed yesterday")
        XCTAssertFalse(result.wantsLastInsertRevision)
        XCTAssertTrue(result.allowsLastInsertRevisionFallback)
    }

    func testRevisionCanCombineWithSubmitCommand() {
        let result = DictationCommandParser.parse(
            "make that warmer enter bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.text, "make that warmer")
        XCTAssertEqual(result.action, .insertAndSubmit)
        XCTAssertTrue(result.wantsLastInsertRevision)
        XCTAssertTrue(result.allowsLastInsertRevisionFallback)
    }

    func testRevisionInstructionSanitizerRemovesCommandWordContamination() {
        let result = DictationCommandParser.sanitizeRevisionInstruction(
            "Make that shorter and warmer. Bubble Make that shorter and warmer",
            commandWord: "bubble"
        )

        XCTAssertEqual(result, "Make that shorter and warmer")
    }

    func testRevisionOutputSanitizerRemovesTrailingCommandWord() {
        let result = DictationCommandParser.removeTrailingCommandWord(
            from: "Could you summarize yesterday's feature quickly? Bubble",
            commandWord: "bubble"
        )

        XCTAssertEqual(result, "Could you summarize yesterday's feature quickly?")
    }

    func testFormCommandRoutesToLLMPlanner() {
        let result = DictationCommandParser.parse(
            "name John Smith email john@example.com company Acme notes called twice form bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.action, .fillFormFields)
        XCTAssertEqual(result.text, "name John Smith email john@example.com company Acme notes called twice")
    }

    func testExplicitComputerCommandRoutesToAppControlPlanner() {
        let result = DictationCommandParser.parse(
            "select India from country computer bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.action, .controlApp)
        XCTAssertEqual(result.text, "select India from country")
        XCTAssertTrue(result.usedCommand)
        XCTAssertFalse(result.allowsLastInsertRevisionFallback)
    }

    func testAgentCommandRoutesToAppControlPlanner() {
        let result = DictationCommandParser.parse(
            "book a flight to Delhi next Friday agent bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.action, .controlApp)
        XCTAssertEqual(result.text, "book a flight to Delhi next Friday")
        XCTAssertTrue(result.usedCommand)
    }

    func testAskCommandRoutesToQuestionWithoutSuffixText() {
        let result = DictationCommandParser.parse(
            "what is Moby Dick ask bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.action, .askQuestion)
        XCTAssertEqual(result.text, "what is Moby Dick")
        XCTAssertTrue(result.usedCommand)
    }

    func testAskCommandRoutesThroughPhoneticBubbleTranscript() {
        let result = DictationCommandParser.parse(
            "What is the difference between throughput and latency Asked Babul",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.action, .askQuestion)
        XCTAssertEqual(result.text, "What is the difference between throughput and latency")
        XCTAssertTrue(result.usedCommand)
    }

    func testQuestionCommandRoutesToQuestionWithoutSuffixText() {
        let result = DictationCommandParser.parse(
            "why did the build fail question bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.action, .askQuestion)
        XCTAssertEqual(result.text, "why did the build fail")
        XCTAssertTrue(result.usedCommand)
    }

    func testActionVerbWithCommandWordRoutesToAppControlPlanner() {
        let result = DictationCommandParser.parse(
            "click submit bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.action, .controlApp)
        XCTAssertEqual(result.text, "click submit")
        XCTAssertTrue(result.usedCommand)
    }

    func testDevanagariComputerCommandRoutesToAppControlPlanner() {
        let result = DictationCommandParser.parse(
            "स्क्रॉल डाउन कंप्यूटर बबल",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.action, .controlApp)
        XCTAssertEqual(result.text, "स्क्रॉल डाउन")
        XCTAssertTrue(result.usedCommand)
    }

    func testTrailingComputerWithoutCommandWordRoutesWhenInstructionIsClearlyAppControl() {
        let result = DictationCommandParser.parse(
            "स्क्रॉल डाउन कंप्यूटर",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.action, .controlApp)
        XCTAssertEqual(result.text, "स्क्रॉल डाउन")
        XCTAssertTrue(result.usedCommand)
    }

    func testDoItCommandRoutesToAppControlPlanner() {
        let result = DictationCommandParser.parse(
            "do it bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(result.action, .controlApp)
        XCTAssertEqual(result.text, "")
        XCTAssertTrue(result.usedCommand)
    }

    func testIncrementalFeedbackDetectsSubmitSuffix() {
        let feedback = DictationCommandParser.incrementalFeedback(
            for: "hello there enter bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(feedback, DictationCommandFeedback(title: "Return after insert", systemImage: "return"))
    }

    func testIncrementalFeedbackDetectsAskSuffix() {
        let feedback = DictationCommandParser.incrementalFeedback(
            for: "what is Moby Dick ask bubble",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertEqual(feedback, DictationCommandFeedback(title: "Ask", systemImage: "sparkles"))
    }

    func testIncrementalFeedbackIgnoresPlainDictation() {
        let feedback = DictationCommandParser.incrementalFeedback(
            for: "click fraud is a serious issue",
            commandsEnabled: true,
            commandWord: "bubble"
        )

        XCTAssertNil(feedback)
    }
}
