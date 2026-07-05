import XCTest
@testable import WhisperBubble

final class AskPromptBuilderTests: XCTestCase {
    func testPromptIncludesPreviousTurnsForFollowUpResolution() {
        let prompt = AskPromptBuilder.userPrompt(
            for: AskRequest(
                question: "Who wrote it?",
                commandWord: "bubble",
                context: AskContext(
                    appName: "Safari",
                    bundleIdentifier: "com.apple.Safari",
                    windowTitle: "Moby Dick - Wikipedia",
                    selectedText: nil,
                    visibleText: ["Moby-Dick is an 1851 novel."]
                ),
                previousTurns: [
                    AskTurn(
                        question: "What is Moby Dick?",
                        answer: "Moby-Dick is a novel about Captain Ahab's pursuit of a whale."
                    )
                ]
            )
        )

        XCTAssertTrue(prompt.contains("## Previous Turns"))
        XCTAssertTrue(prompt.contains("\"question\" : \"What is Moby Dick?\""))
        XCTAssertTrue(prompt.contains("\"answer\" : \"Moby-Dick is a novel about Captain Ahab's pursuit of a whale.\""))
        XCTAssertTrue(prompt.contains("Use these only to resolve follow-up references"))
        XCTAssertTrue(prompt.contains("Moby Dick - Wikipedia"))
    }

    func testStreamingPromptRequestsPlainTextOnly() {
        let prompt = AskPromptBuilder.streamingUserPrompt(
            for: Self.followUpRequest()
        )

        XCTAssertTrue(prompt.contains("Plain text only"))
        XCTAssertTrue(prompt.contains("Answer as plain text only."))
        XCTAssertFalse(prompt.contains("Return only JSON matching the response schema."))
    }

    func testEnrichmentPromptIncludesDraftAnswerAndDisplaySpecContract() {
        let prompt = AskPromptBuilder.enrichmentUserPrompt(
            for: Self.followUpRequest(),
            draftAnswer: "Herman Melville wrote it."
        )

        XCTAssertTrue(prompt.contains("## Draft Streamed Answer"))
        XCTAssertTrue(prompt.contains("Herman Melville wrote it."))
        XCTAssertTrue(prompt.contains("\"display_spec\" : \"Optional native card grammar"))
        XCTAssertTrue(prompt.contains("Return only JSON matching the response schema."))
    }

    private static func followUpRequest() -> AskRequest {
        AskRequest(
            question: "Who wrote it?",
            commandWord: "bubble",
            context: AskContext(
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                windowTitle: "Moby Dick - Wikipedia",
                selectedText: nil,
                visibleText: ["Moby-Dick is an 1851 novel."]
            ),
            previousTurns: [
                AskTurn(
                    question: "What is Moby Dick?",
                    answer: "Moby-Dick is a novel about Captain Ahab's pursuit of a whale."
                )
            ]
        )
    }
}
