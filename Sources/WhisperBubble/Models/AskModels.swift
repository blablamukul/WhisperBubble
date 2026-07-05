import Foundation

struct AskContext: Equatable, Sendable {
    let appName: String?
    let bundleIdentifier: String?
    let windowTitle: String?
    let selectedText: String?
    let visibleText: [String]
}

struct AskTurn: Equatable, Codable, Sendable {
    let question: String
    let answer: String
}

struct AskRequest: Equatable, Sendable {
    let question: String
    let commandWord: String
    let context: AskContext
    let previousTurns: [AskTurn]
}

struct AskResponse: Equatable, Sendable {
    let answer: String
    let suggestedAction: String
    let displaySpec: ResultDisplaySpec?

    init(answer: String, suggestedAction: String, displaySpec: ResultDisplaySpec? = nil) {
        self.answer = answer
        self.suggestedAction = suggestedAction
        self.displaySpec = displaySpec
    }
}

enum AskPromptBuilder {
    static func userPrompt(for request: AskRequest) -> String {
        basePrompt(
            for: request,
            outputContract: [
                "answer": "Concise answer for the user. Use context and previous turns when relevant; say what is missing if context is insufficient.",
                "suggested_action": "Optional single computer-use instruction for a follow-up button, or empty string.",
                "display_spec": "Optional native card grammar. Use empty blocks when plain text is enough."
            ],
            closingInstruction: "Return only JSON matching the response schema."
        )
    }

    static func streamingUserPrompt(for request: AskRequest) -> String {
        basePrompt(
            for: request,
            outputContract: [
                "answer": "Plain text only. No JSON. No markdown fence."
            ],
            closingInstruction: "Answer as plain text only."
        )
    }

    static func enrichmentUserPrompt(for request: AskRequest, draftAnswer: String) -> String {
        """
        \(basePrompt(
            for: request,
            outputContract: [
                "answer": "The final answer text, usually the provided draft answer.",
                "suggested_action": "Optional single computer-use instruction for a follow-up button, or empty string.",
                "display_spec": "Optional native card grammar for this same answer. Use empty blocks when plain text is enough."
            ],
            closingInstruction: "Return only JSON matching the response schema."
        ))

        ## Draft Streamed Answer
        \(markdownFence(language: "text", draftAnswer))
        """
    }

    private static func basePrompt(
        for request: AskRequest,
        outputContract: [String: Any],
        closingInstruction: String
    ) -> String {
        let previousTurns = request.previousTurns.map { turn in
            [
                "question": turn.question,
                "answer": turn.answer
            ]
        }

        return """
        # Ask Request

        ## Question
        \(markdownFence(language: "text", request.question))

        ## Command Word
        \(markdownFence(language: "text", request.commandWord))

        ## Previous Turns
        Use these only to resolve follow-up references such as "it", "that", "who wrote it", or "why".

        \(markdownFence(language: "json", markdownJSON(previousTurns)))

        ## Context
        \(markdownFence(language: "json", markdownJSON([
            "frontmost_app": [
                "name": request.context.appName ?? "",
                "bundle_identifier": request.context.bundleIdentifier ?? "",
                "window_title": request.context.windowTitle ?? ""
            ],
            "selected_text": request.context.selectedText ?? "",
            "visible_text": request.context.visibleText
        ])))

        ## Output Contract
        \(markdownFence(language: "json", markdownJSON(outputContract)))

        \(closingInstruction)
        """
    }
}
