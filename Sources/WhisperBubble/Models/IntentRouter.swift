import Foundation
import OSLog

private let intentLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "IntentRouter"
)

enum IntentKind: String, Codable, Equatable, CaseIterable {
    case insert
    case rewriteInsert = "rewrite_insert"
    case rewriteSelection = "rewrite_selection"
    case localAction = "local_action"
    case fillForm = "fill_form"
    case computerUse = "computer_use"
    case question
    case lastInsertRevision = "last_insert_revision"
    case copyOnly = "copy_only"
    case cancel
    case undo
    case askConfirm = "ask_confirm"
}

enum IntentAfterInsert: String, Codable, Equatable, CaseIterable {
    case none
    case enter
    case tab
    case submit
}

enum IntentLocalAction: String, Codable, Equatable, CaseIterable {
    case none
    case moveNextField = "move_next_field"
    case movePreviousField = "move_previous_field"
    case clearField = "clear_field"
    case pressEscape = "press_escape"
    case copy
    case cancel
    case undo
}

enum IntentRisk: String, Codable, Equatable, CaseIterable, Comparable {
    case low
    case medium
    case high

    static func < (lhs: IntentRisk, rhs: IntentRisk) -> Bool {
        lhs.rank < rhs.rank
    }

    private var rank: Int {
        switch self {
        case .low:
            0
        case .medium:
            1
        case .high:
            2
        }
    }
}

enum IntentRouteSource: String, Equatable {
    case deterministic
    case llm
    case deterministicFallback
}

struct IntentDecision: Codable, Equatable {
    var kind: IntentKind
    var contentText: String
    var instruction: String
    var afterInsert: IntentAfterInsert
    var localAction: IntentLocalAction
    var targetHint: String
    var risk: IntentRisk
    var requiresConfirmation: Bool
    var confidence: Double
    var reason: String

    enum CodingKeys: String, CodingKey {
        case kind = "intent"
        case contentText = "content_text"
        case instruction
        case afterInsert = "after_insert"
        case localAction = "local_action"
        case targetHint = "target_hint"
        case risk
        case requiresConfirmation = "requires_confirmation"
        case confidence
        case reason
    }
}

struct IntentRouteRequest: Equatable {
    let transcript: String
    let commandWord: String
    let selectedText: String?
    let lastInsertText: String?
    let focusedRole: String?
    let visibleFields: [FormFieldCandidateDescriptor]
    let visibleControls: [ComputerUseControlDescriptor]
    let appName: String?
    let bundleIdentifier: String?
    var voiceSnippets: [VoiceSnippet] = []
}

struct IntentRoutingResult: Equatable {
    let command: DictationCommandResult
    let decision: IntentDecision
    let source: IntentRouteSource
}

enum IntentRouter {
    static func shouldCaptureFields(
        transcript: String,
        commandsEnabled: Bool,
        commandWord: String
    ) -> Bool {
        guard commandsEnabled else { return false }
        let words = normalizedWords(in: transcript)
        let token = normalizedCommandWord(commandWord)
        guard !words.isEmpty else { return false }
        if hasSuffix(["form", token], words: words) {
            return true
        }
        if words.prefix(3) == ["fill", "this", "form"] || words.prefix(2) == ["fill", "form"] {
            return true
        }
        let fieldHints: Set<String> = ["name", "email", "mail", "phone", "company", "country", "address"]
        return words.filter { fieldHints.contains($0) }.count >= 2
    }

    static func shouldCaptureControls(
        transcript: String,
        commandsEnabled: Bool,
        commandWord: String
    ) -> Bool {
        guard commandsEnabled else { return false }
        let words = normalizedWords(in: transcript)
        let token = normalizedCommandWord(commandWord)
        guard !words.isEmpty else { return false }
        if hasSuffix(["computer", token], words: words)
            || hasSuffix(["control", token], words: words)
            || hasSuffix(["action", token], words: words)
            || hasSuffix(["act", token], words: words)
            || hasSuffix(["agent", token], words: words) {
            return true
        }
        if hasSuffix([token], words: words),
           let first = words.dropLast().first,
           computerUseLeadingVerbs.contains(first) {
            return true
        }
        if let first = words.first,
           computerUseLeadingVerbs.contains(first) {
            return true
        }
        return false
    }

    static func route(
        _ request: IntentRouteRequest,
        commandsEnabled: Bool,
        llmService: LLMService?
    ) async -> IntentRoutingResult {
        let deterministic = deterministicRoute(request, commandsEnabled: commandsEnabled)

        guard commandsEnabled,
              shouldAskLLM(for: request, deterministic: deterministic),
              let llmService
        else {
            log(deterministic)
            return deterministic
        }

        do {
            var decision = try await llmService.routeIntent(request)
            applyPolicy(to: &decision, request: request)
            guard canApplyLLMDecision(decision, request: request) else {
                let fallback = IntentRoutingResult(
                    command: deterministic.command,
                    decision: deterministic.decision,
                    source: .deterministicFallback
                )
                log(fallback)
                return fallback
            }

            let result = IntentRoutingResult(
                command: command(from: decision),
                decision: decision,
                source: .llm
            )
            log(result)
            return result
        } catch {
            intentLogger.error("LLM intent route failed error=\(error.localizedDescription, privacy: .public)")
            let fallback = IntentRoutingResult(
                command: deterministic.command,
                decision: deterministic.decision,
                source: .deterministicFallback
            )
            log(fallback)
            return fallback
        }
    }

    static func policyRisk(forComputerUse instruction: String, steps: [ComputerUseStep] = []) -> IntentRisk {
        let text = ([instruction] + steps.map { "\($0.action) \($0.label) \($0.value) \($0.key)" })
            .joined(separator: " ")
        let words = Set(normalizedWords(in: text))

        let highRisk: Set<String> = [
            "submit", "send", "delete", "remove", "trash", "purchase", "buy",
            "pay", "order", "book", "cancel", "confirm", "approve", "archive"
        ]
        if !words.isDisjoint(with: highRisk) {
            return .high
        }

        let mediumRisk: Set<String> = ["select", "choose", "open", "close", "clear", "go", "navigate"]
        if !words.isDisjoint(with: mediumRisk) {
            return .medium
        }

        return .low
    }

    private static func deterministicRoute(
        _ request: IntentRouteRequest,
        commandsEnabled: Bool
    ) -> IntentRoutingResult {
        let commandResult = DictationCommandParser.parse(
            request.transcript,
            commandsEnabled: commandsEnabled,
            commandWord: request.commandWord,
            voiceSnippets: request.voiceSnippets
        )

        var decision = decision(from: commandResult, request: request)
        applyPolicy(to: &decision, request: request)

        if commandResult.usedCommand || commandResult.action != .insert || commandResult.requestedMode != nil
            || commandResult.wantsSelectionRewrite || commandResult.wantsLastInsertRevision {
            return IntentRoutingResult(command: commandResult, decision: decision, source: .deterministic)
        }

        let words = normalizedWords(in: request.transcript)
        if looksLikeSelectionRewriteInstruction(words) {
            let selectionDecision = IntentDecision(
                kind: .rewriteSelection,
                contentText: "",
                instruction: request.transcript.trimmingCharacters(in: .whitespacesAndNewlines),
                afterInsert: .none,
                localAction: .none,
                targetHint: "",
                risk: .low,
                requiresConfirmation: false,
                confidence: 0.88,
                reason: "Selected text plus rewrite-style instruction."
            )
            return IntentRoutingResult(
                command: command(from: selectionDecision),
                decision: selectionDecision,
                source: .deterministic
            )
        }

        if !request.visibleFields.isEmpty,
           looksLikeFormFillInstruction(words) {
            let formDecision = IntentDecision(
                kind: .fillForm,
                contentText: request.transcript.trimmingCharacters(in: .whitespacesAndNewlines),
                instruction: request.transcript.trimmingCharacters(in: .whitespacesAndNewlines),
                afterInsert: .none,
                localAction: .none,
                targetHint: "",
                risk: .medium,
                requiresConfirmation: false,
                confidence: 0.82,
                reason: "Form-like instruction with visible fields."
            )
            return IntentRoutingResult(
                command: command(from: formDecision),
                decision: formDecision,
                source: .deterministic
            )
        }

        if looksLikeImplicitQuestion(words, request: request) {
            let question = request.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            let questionDecision = IntentDecision(
                kind: .question,
                contentText: question,
                instruction: question,
                afterInsert: .none,
                localAction: .none,
                targetHint: "",
                risk: .low,
                requiresConfirmation: false,
                confidence: 0.78,
                reason: "Interrogative utterance outside a focused text field."
            )
            return IntentRoutingResult(
                command: command(from: questionDecision),
                decision: questionDecision,
                source: .deterministic
            )
        }

        return IntentRoutingResult(command: commandResult, decision: decision, source: .deterministic)
    }

    private static func shouldAskLLM(
        for request: IntentRouteRequest,
        deterministic: IntentRoutingResult
    ) -> Bool {
        guard deterministic.source == .deterministic,
              deterministic.command.action == .insert,
              !deterministic.command.usedCommand
        else {
            return false
        }

        let words = normalizedWords(in: request.transcript)
        guard !words.isEmpty else { return false }

        if selectionRewriteLeadingVerbs.contains(words[0]),
           words.contains(where: { ["this", "that", "selected", "selection", "text"].contains($0) }) {
            return true
        }

        if !request.visibleFields.isEmpty,
           looksLikeFormFillInstruction(words) {
            return true
        }

        if shouldRouteImplicitComputerUseToLLM(
            transcript: request.transcript,
            visibleControls: request.visibleControls
        ) {
            return true
        }

        if looksLikeImplicitQuestion(words, request: request) {
            return true
        }

        return false
    }

    static func shouldRouteImplicitComputerUseToLLM(
        transcript: String,
        visibleControls: [ComputerUseControlDescriptor]
    ) -> Bool {
        let words = normalizedWords(in: transcript)
        guard let first = words.first,
              computerUseLeadingVerbs.contains(first),
              !visibleControls.isEmpty
        else {
            return false
        }

        let objectTokens = words
            .dropFirst()
            .filter { !computerUseObjectStopWords.contains($0) }
        guard !objectTokens.isEmpty else { return false }

        return visibleControls.contains { control in
            let controlTokens = Set(
                normalizedWords(
                    in: ([control.label, control.valuePreview ?? ""] + control.nearbyText)
                        .joined(separator: " ")
                )
                .filter { !computerUseObjectStopWords.contains($0) }
            )
            return objectTokens.contains { controlTokens.contains($0) }
        }
    }

    private static func canApplyLLMDecision(
        _ decision: IntentDecision,
        request: IntentRouteRequest
    ) -> Bool {
        guard decision.confidence >= 0.62 else { return false }

        switch decision.kind {
        case .insert, .rewriteInsert, .copyOnly, .cancel, .undo, .localAction, .question:
            return true
        case .rewriteSelection:
            return true
        case .fillForm:
            return !request.visibleFields.isEmpty || hasCommandWordSuffix(request, suffix: "form")
        case .computerUse:
            return !request.visibleControls.isEmpty || hasExplicitComputerUseSuffix(request)
        case .lastInsertRevision:
            return request.lastInsertText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                && hasCommandWordSuffix(request)
        case .askConfirm:
            return decision.requiresConfirmation
        }
    }

    private static func applyPolicy(to decision: inout IntentDecision, request: IntentRouteRequest) {
        switch decision.kind {
        case .computerUse:
            let policyRisk = policyRisk(forComputerUse: decision.instruction.isEmpty ? request.transcript : decision.instruction)
            decision.risk = max(decision.risk, policyRisk)
            decision.requiresConfirmation = decision.requiresConfirmation || decision.risk == .high
        case .fillForm:
            decision.risk = max(decision.risk, .medium)
        case .localAction:
            if decision.localAction == .clearField || decision.localAction == .undo {
                decision.risk = max(decision.risk, .medium)
            }
        case .insert:
            if decision.afterInsert == .submit {
                decision.risk = max(decision.risk, .medium)
            }
        case .undo:
            decision.risk = max(decision.risk, .medium)
        default:
            break
        }
    }

    private static func decision(
        from command: DictationCommandResult,
        request: IntentRouteRequest
    ) -> IntentDecision {
        let kind: IntentKind
        var afterInsert: IntentAfterInsert = .none
        var localAction: IntentLocalAction = .none
        var instruction = command.text
        var contentText = command.text
        var risk: IntentRisk = .low
        var requiresConfirmation = false

        switch command.action {
        case .insert:
            if command.requestedMode == .rewriteSelection || command.wantsSelectionRewrite {
                kind = .rewriteSelection
                contentText = ""
            } else if command.requestedMode != nil {
                kind = .rewriteInsert
            } else if command.wantsLastInsertRevision {
                kind = .lastInsertRevision
            } else {
                kind = .insert
                instruction = ""
            }
        case .insertAndSubmit:
            kind = .insert
            afterInsert = .submit
            instruction = ""
            risk = .medium
        case .insertAndAdvanceField:
            kind = .insert
            afterInsert = .tab
            instruction = ""
        case .moveToNextField:
            kind = .localAction
            contentText = ""
            localAction = .moveNextField
        case .moveToPreviousField:
            kind = .localAction
            contentText = ""
            localAction = .movePreviousField
        case .clearField:
            kind = .localAction
            contentText = ""
            localAction = .clearField
            risk = .medium
        case .fillFormFields:
            kind = .fillForm
            contentText = command.text
            risk = .medium
        case .controlApp:
            kind = .computerUse
            contentText = ""
            risk = policyRisk(forComputerUse: command.text)
            requiresConfirmation = risk == .high
        case .askQuestion:
            kind = .question
            contentText = command.text
            instruction = command.text
        case .copyOnly:
            kind = .copyOnly
            localAction = .copy
            instruction = ""
        case .cancelToClipboard:
            kind = command.text.isEmpty ? .cancel : .copyOnly
            localAction = command.text.isEmpty ? .cancel : .copy
            instruction = ""
        case .undoLastInsert:
            kind = .undo
            contentText = ""
            localAction = .undo
            risk = .medium
        }

        return IntentDecision(
            kind: kind,
            contentText: contentText,
            instruction: instruction,
            afterInsert: afterInsert,
            localAction: localAction,
            targetHint: "",
            risk: risk,
            requiresConfirmation: requiresConfirmation,
            confidence: command.usedCommand ? 0.96 : 0.74,
            reason: command.usedCommand ? "Matched local voice command." : "Default deterministic route."
        )
    }

    private static func command(from decision: IntentDecision) -> DictationCommandResult {
        switch decision.kind {
        case .insert:
            switch decision.afterInsert {
            case .enter, .submit:
                return result(text: decision.contentText, action: .insertAndSubmit)
            case .tab:
                return result(text: decision.contentText, action: .insertAndAdvanceField)
            case .none:
                return result(text: decision.contentText, action: .insert)
            }
        case .rewriteInsert:
            return result(
                text: decision.contentText,
                action: .insert,
                requestedMode: rewriteMode(from: decision)
            )
        case .rewriteSelection:
            return result(
                text: decision.instruction.nilIfEmpty ?? decision.contentText,
                action: .insert,
                requestedMode: .rewriteSelection,
                wantsSelectionRewrite: true
            )
        case .localAction:
            switch decision.localAction {
            case .moveNextField:
                return result(text: "", action: .moveToNextField)
            case .movePreviousField:
                return result(text: "", action: .moveToPreviousField)
            case .clearField:
                return result(text: "", action: .clearField)
            case .pressEscape:
                return result(text: "press escape", action: .controlApp)
            case .copy:
                return result(text: decision.contentText, action: .copyOnly)
            case .cancel:
                return result(text: "", action: .cancelToClipboard)
            case .undo:
                return result(text: "", action: .undoLastInsert)
            case .none:
                return result(text: decision.contentText, action: .insert)
            }
        case .fillForm:
            return result(
                text: decision.contentText.nilIfEmpty ?? decision.instruction,
                action: .fillFormFields
            )
        case .computerUse, .askConfirm:
            return result(
                text: decision.instruction.nilIfEmpty ?? decision.contentText,
                action: .controlApp
            )
        case .question:
            return result(
                text: decision.instruction.nilIfEmpty ?? decision.contentText,
                action: .askQuestion
            )
        case .lastInsertRevision:
            return result(
                text: decision.instruction.nilIfEmpty ?? decision.contentText,
                action: .insert,
                wantsLastInsertRevision: true,
                allowsLastInsertRevisionFallback: true
            )
        case .copyOnly:
            return result(text: decision.contentText, action: .copyOnly)
        case .cancel:
            return result(text: "", action: .cancelToClipboard)
        case .undo:
            return result(text: "", action: .undoLastInsert)
        }
    }

    private static func result(
        text: String,
        action: DictationAction,
        requestedMode: DictationMode? = nil,
        wantsSelectionRewrite: Bool = false,
        wantsLastInsertRevision: Bool = false,
        allowsLastInsertRevisionFallback: Bool = false
    ) -> DictationCommandResult {
        DictationCommandResult(
            text: text,
            action: action,
            usedCommand: true,
            requestedMode: requestedMode,
            wantsSelectionRewrite: wantsSelectionRewrite,
            wantsLastInsertRevision: wantsLastInsertRevision,
            allowsLastInsertRevisionFallback: allowsLastInsertRevisionFallback
        )
    }

    private static func rewriteMode(from decision: IntentDecision) -> DictationMode {
        let text = "\(decision.instruction) \(decision.targetHint)".lowercased()
        if text.contains("bullet") {
            return .bullets
        }
        if text.contains("email") || text.contains("reply") || text.contains("message") {
            return .emailReply
        }
        if text.contains("code") || text.contains("comment") || text.contains("developer") {
            return .codeComment
        }
        return .polished
    }

    private static func looksLikeSelectionRewriteInstruction(_ words: [String]) -> Bool {
        guard let first = words.first, selectionRewriteLeadingVerbs.contains(first) else {
            return false
        }
        return words.contains { ["this", "that", "selected", "selection", "text"].contains($0) }
    }

    private static func looksLikeFormFillInstruction(_ words: [String]) -> Bool {
        if words.prefix(3) == ["fill", "this", "form"] || words.prefix(2) == ["fill", "form"] {
            return true
        }
        let fieldHints: Set<String> = ["name", "email", "mail", "phone", "company", "country", "address"]
        return words.filter { fieldHints.contains($0) }.count >= 2
            && words.contains { ["form", "field", "fields"].contains($0) }
    }

    private static func hasCommandWordSuffix(_ request: IntentRouteRequest, suffix: String? = nil) -> Bool {
        let words = normalizedWords(in: request.transcript)
        let token = normalizedCommandWord(request.commandWord)
        guard !token.isEmpty else { return false }
        if let suffix {
            return hasSuffix([suffix, token], words: words)
        }
        return hasSuffix([token], words: words)
    }

    private static func hasExplicitComputerUseSuffix(_ request: IntentRouteRequest) -> Bool {
        let words = normalizedWords(in: request.transcript)
        let token = normalizedCommandWord(request.commandWord)
        return hasSuffix(["computer", token], words: words)
            || hasSuffix(["control", token], words: words)
            || hasSuffix(["action", token], words: words)
            || hasSuffix(["act", token], words: words)
            || hasSuffix(["agent", token], words: words)
    }

    private static func hasSelectedText(_ request: IntentRouteRequest) -> Bool {
        request.selectedText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private static func looksLikeImplicitQuestion(_ words: [String], request: IntentRouteRequest) -> Bool {
        guard let first = words.first,
              interrogativeOpeners.contains(first),
              !focusedRoleLooksEditable(request.focusedRole)
        else {
            return false
        }

        return !shouldRouteImplicitComputerUseToLLM(
            transcript: request.transcript,
            visibleControls: request.visibleControls
        )
    }

    private static func focusedRoleLooksEditable(_ role: String?) -> Bool {
        guard let role = role?.lowercased() else { return false }
        return role.contains("textfield")
            || role.contains("textarea")
            || role.contains("combobox")
            || role.contains("searchfield")
    }

    private static func hasSuffix(_ suffix: [String], words: [String]) -> Bool {
        guard !suffix.isEmpty, words.count >= suffix.count else { return false }
        return Array(words.suffix(suffix.count)) == suffix
    }

    private static func normalizedWords(in text: String) -> [String] {
        text.split { $0.isWhitespace }
            .map { word in
                normalizedSpokenAlias(
                    word.lowercased()
                    .trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
                )
            }
            .filter { !$0.isEmpty }
    }

    private static func normalizedSpokenAlias(_ word: String) -> String {
        switch word {
        case "babul", "babal", "babble", "bubel", "buble", "बबल":
            return "bubble"
        case "asked", "आस्क", "अस्क":
            return "ask"
        case "कंप्यूटर":
            return "computer"
        case "कंट्रोल":
            return "control"
        case "एक्शन":
            return "action"
        case "एजेंट":
            return "agent"
        case "स्क्रॉल":
            return "scroll"
        case "ओपन":
            return "open"
        case "क्लिक":
            return "click"
        case "सेलेक्ट":
            return "select"
        case "टाइप":
            return "type"
        case "डाउन":
            return "down"
        default:
            return word
        }
    }

    private static func normalizedCommandWord(_ text: String) -> String {
        normalizedWords(in: text).first ?? ""
    }

    private static let selectionRewriteLeadingVerbs: Set<String> = [
        "make", "rewrite", "rephrase", "shorten", "expand", "summarize",
        "turn", "convert", "change", "fix", "improve", "polish", "clean",
        "simplify", "sweeten", "warm", "soften", "translate"
    ]

    private static let computerUseLeadingVerbs: Set<String> = [
        "click", "press", "tap", "select", "choose", "open", "close",
        "focus", "scroll", "check", "uncheck", "toggle", "type",
        "fill", "set", "pick", "delete", "go", "book"
    ]

    private static let computerUseObjectStopWords: Set<String> = [
        "a", "an", "the", "to", "on", "in", "into", "this", "that",
        "button", "field", "menu", "item", "option", "control", "link"
    ]

    private static let interrogativeOpeners: Set<String> = [
        "what", "why", "how", "when", "who", "where", "can", "does",
        "do", "is", "are", "should", "would", "could", "will"
    ]

    private static func log(_ result: IntentRoutingResult) {
        intentLogger.notice(
            "Intent routed source=\(result.source.rawValue, privacy: .public) intent=\(result.decision.kind.rawValue, privacy: .public) action=\(result.command.action.statusLabel, privacy: .public) risk=\(result.decision.risk.rawValue, privacy: .public) confirm=\(result.decision.requiresConfirmation, privacy: .public) confidence=\(result.decision.confidence, privacy: .public)"
        )
    }
}

private extension String {
    var nilIfEmpty: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
