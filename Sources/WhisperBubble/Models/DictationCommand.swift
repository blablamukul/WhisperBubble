import Foundation

enum DictationAction: Equatable {
    case insert
    case insertAndSubmit
    case insertAndAdvanceField
    case moveToNextField
    case moveToPreviousField
    case clearField
    case fillFormFields
    case controlApp
    case askQuestion
    case copyOnly
    case cancelToClipboard
    case undoLastInsert

    var statusLabel: String {
        switch self {
        case .insert:
            "Inserted"
        case .insertAndSubmit:
            "Inserted"
        case .insertAndAdvanceField, .moveToNextField:
            "Next Field"
        case .moveToPreviousField:
            "Previous Field"
        case .clearField:
            "Cleared"
        case .fillFormFields:
            "Filled Form"
        case .controlApp:
            "Controlled App"
        case .askQuestion:
            "Answered"
        case .copyOnly:
            "Copied"
        case .cancelToClipboard:
            "Copied"
        case .undoLastInsert:
            "Undone"
        }
    }
}

struct DictationCommandResult: Equatable {
    let text: String
    let action: DictationAction
    let usedCommand: Bool
    let requestedMode: DictationMode?
    let wantsSelectionRewrite: Bool
    let wantsLastInsertRevision: Bool
    let allowsLastInsertRevisionFallback: Bool
}

struct DictationCommandFeedback: Equatable {
    let title: String
    let systemImage: String
}

enum DictationCommandParser {
    static func incrementalFeedback(
        for transcript: String,
        commandsEnabled: Bool,
        commandWord: String,
        voiceSnippets: [VoiceSnippet] = []
    ) -> DictationCommandFeedback? {
        let result = parse(
            transcript,
            commandsEnabled: commandsEnabled,
            commandWord: commandWord,
            voiceSnippets: voiceSnippets
        )
        guard result.usedCommand else { return nil }

        if result.wantsSelectionRewrite || result.requestedMode != nil {
            return DictationCommandFeedback(title: rewriteFeedbackTitle(for: result.requestedMode), systemImage: "wand.and.sparkles")
        }

        switch result.action {
        case .insert:
            if !voiceSnippets.isEmpty, !result.text.isEmpty {
                return DictationCommandFeedback(title: "Snippet", systemImage: "text.quote")
            }
            return DictationCommandFeedback(title: "Command word", systemImage: "command")
        case .insertAndSubmit:
            return DictationCommandFeedback(title: "Return after insert", systemImage: "return")
        case .insertAndAdvanceField, .moveToNextField:
            return DictationCommandFeedback(title: "Next field", systemImage: "arrow.forward.to.line")
        case .moveToPreviousField:
            return DictationCommandFeedback(title: "Previous field", systemImage: "arrow.backward.to.line")
        case .clearField:
            return DictationCommandFeedback(title: "Clear field", systemImage: "delete.left")
        case .fillFormFields:
            return DictationCommandFeedback(title: "Fill form", systemImage: "list.bullet.rectangle.portrait")
        case .controlApp:
            return DictationCommandFeedback(title: "Computer use", systemImage: "cursorarrow.click.2")
        case .askQuestion:
            return DictationCommandFeedback(title: "Ask", systemImage: "sparkles")
        case .copyOnly:
            return DictationCommandFeedback(title: "Copy only", systemImage: "doc.on.doc")
        case .cancelToClipboard:
            return DictationCommandFeedback(title: "Copy instead", systemImage: "doc.on.clipboard")
        case .undoLastInsert:
            return DictationCommandFeedback(title: "Undo last insert", systemImage: "arrow.uturn.backward")
        }
    }

    static func parse(
        _ transcript: String,
        commandsEnabled: Bool,
        commandWord: String,
        voiceSnippets: [VoiceSnippet] = []
    ) -> DictationCommandResult {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard commandsEnabled, !trimmed.isEmpty else {
            return result(text: trimmed, action: .insert, usedCommand: false)
        }

        let token = normalizedCommandWord(commandWord)
        guard !token.isEmpty else {
            return result(text: trimmed, action: .insert, usedCommand: false)
        }

        if hasSuffix(["undo", "last", token], in: trimmed)
            || hasSuffix(["undo", "previous", token], in: trimmed) {
            return result(text: "", action: .undoLastInsert, usedCommand: true)
        }

        if hasSuffix(["form", token], in: trimmed) {
            let formText = removingSuffix(2, from: trimmed)
            return result(
                text: formText,
                action: .fillFormFields,
                usedCommand: true
            )
        }

        let askSuffixes = [
            ["ask", token],
            ["question", token]
        ]
        for suffix in askSuffixes where hasSuffix(suffix, in: trimmed) {
            return result(
                text: removingSuffix(suffix.count, from: trimmed),
                action: .askQuestion,
                usedCommand: true
            )
        }

        let computerUseSuffixes = [
            ["computer", token],
            ["control", token],
            ["action", token],
            ["act", token],
            ["agent", token]
        ]
        for suffix in computerUseSuffixes where hasSuffix(suffix, in: trimmed) {
            return result(
                text: removingSuffix(suffix.count, from: trimmed),
                action: .controlApp,
                usedCommand: true
            )
        }

        if hasSuffix(["computer"], in: trimmed), normalizedWords(in: trimmed).count > 1 {
            let textWithoutComputerSuffix = removingSuffix(1, from: trimmed)
            if looksLikeComputerUseInstruction(textWithoutComputerSuffix) {
                return result(
                    text: textWithoutComputerSuffix,
                    action: .controlApp,
                    usedCommand: true
                )
            }
        }

        if let snippet = matchingSnippet(in: trimmed, commandWord: token, snippets: voiceSnippets) {
            return result(
                text: snippet.expansion.trimmingCharacters(in: .whitespacesAndNewlines),
                action: .insert,
                usedCommand: true
            )
        }

        if hasSuffix([token], in: trimmed), normalizedWords(in: trimmed).count > 1 {
            let textWithoutToken = removingSuffix(1, from: trimmed)
            if looksLikeComputerUseInstruction(textWithoutToken) {
                return result(
                    text: textWithoutToken,
                    action: .controlApp,
                    usedCommand: true
                )
            }
        }

        let commandPatterns: [([String], DictationAction)] = [
            (["do", "it", token], .controlApp),
            (["enter", token], .insertAndSubmit),
            (["send", token], .insertAndSubmit),
            (["submit", token], .insertAndSubmit),
            (["return", token], .insertAndSubmit),
            (["tab", token], .insertAndAdvanceField),
            (["next", token], .insertAndAdvanceField),
            (["next", "field", token], .insertAndAdvanceField),
            (["back", token], .moveToPreviousField),
            (["previous", token], .moveToPreviousField),
            (["previous", "field", token], .moveToPreviousField),
            (["clear", token], .clearField),
            (["clear", "field", token], .clearField),
            (["copy", token], .copyOnly),
            (["copy", "that", token], .copyOnly),
            (["scratch", "that", token], .cancelToClipboard),
            (["scratch", token], .cancelToClipboard),
            (["cancel", token], .cancelToClipboard),
            (["discard", token], .cancelToClipboard),
            (["never", "mind", token], .cancelToClipboard),
            (["nevermind", token], .cancelToClipboard),
            (["undo", token], .cancelToClipboard)
        ]

        for (words, action) in commandPatterns where hasSuffix(words, in: trimmed) {
            let commandText = removingSuffix(words.count, from: trimmed)
            return result(
                text: commandText,
                action: action,
                usedCommand: true,
                wantsLastInsertRevision: looksLikeLastInsertRevisionInstruction(commandText),
                allowsLastInsertRevisionFallback: !commandText.isEmpty
            )
        }

        let rewritePatterns: [([String], DictationMode)] = [
            (["polish", token], .polished),
            (["polished", token], .polished),
            (["clean", "up", token], .polished),
            (["rewrite", token], .polished),
            (["bullets", token], .bullets),
            (["bullet", token], .bullets),
            (["bullet", "points", token], .bullets),
            (["email", token], .emailReply),
            (["reply", token], .emailReply),
            (["message", token], .emailReply),
            (["code", token], .codeComment),
            (["comment", token], .codeComment),
            (["developer", "note", token], .codeComment),
            (["selection", token], .rewriteSelection),
            (["selected", "text", token], .rewriteSelection)
        ]

        for (words, mode) in rewritePatterns where hasSuffix(words, in: trimmed) {
            return result(
                text: removingSuffix(words.count, from: trimmed),
                action: .insert,
                usedCommand: true,
                requestedMode: mode,
                wantsSelectionRewrite: mode == .rewriteSelection
            )
        }

        if hasSuffix([token], in: trimmed), normalizedWords(in: trimmed).count > 1 {
            let textWithoutToken = removingSuffix(1, from: trimmed)
            let wantsSelectionRewrite = looksLikeSelectionRewriteInstruction(textWithoutToken)
            return result(
                text: textWithoutToken,
                action: .insert,
                usedCommand: true,
                requestedMode: wantsSelectionRewrite ? .rewriteSelection : nil,
                wantsSelectionRewrite: wantsSelectionRewrite,
                wantsLastInsertRevision: looksLikeLastInsertRevisionInstruction(textWithoutToken),
                allowsLastInsertRevisionFallback: true
            )
        }

        let wantsSelectionRewrite = looksLikeSelectionRewriteInstruction(trimmed)
        return result(
            text: trimmed,
            action: .insert,
            usedCommand: false,
            requestedMode: wantsSelectionRewrite ? .rewriteSelection : nil,
            wantsSelectionRewrite: wantsSelectionRewrite
        )
    }

    static func looksLikeSelectionRewriteInstruction(_ text: String) -> Bool {
        let words = normalizedWords(in: text)
        guard let first = words.first else { return false }
        let leadingVerbs: Set<String> = [
            "make", "rewrite", "rephrase", "shorten", "expand", "summarize",
            "turn", "convert", "change", "fix", "improve", "polish", "clean",
            "simplify", "sweeten", "warm", "soften", "translate"
        ]
        guard leadingVerbs.contains(first) else { return false }
        return words.contains("this")
            || words.contains("that")
            || words.contains("selected")
            || words.contains("selection")
            || words.contains("text")
    }

    static func looksLikeLastInsertRevisionInstruction(_ text: String) -> Bool {
        let words = normalizedWords(in: text)
        guard let first = words.first else { return false }
        let revisionVerbs: Set<String> = [
            "make", "rewrite", "rephrase", "shorten", "expand", "summarize",
            "turn", "convert", "change", "fix", "improve", "polish", "clean",
            "simplify", "sweeten", "warm", "soften", "replace"
        ]
        guard revisionVerbs.contains(first) else { return false }

        if ["replace", "change", "fix"].contains(first) {
            return true
        }

        return words.contains("that")
            || words.contains("last")
            || words.contains("previous")
            || words.contains("it")
            || words.contains("one")
    }

    static func looksLikeComputerUseInstruction(_ text: String) -> Bool {
        let words = normalizedWords(in: text)
        guard let first = words.first else { return false }

        let leadingVerbs: Set<String> = [
            "click", "press", "tap", "select", "choose", "open", "close",
            "focus", "scroll", "check", "uncheck", "toggle", "type",
            "fill", "set", "pick", "delete", "book"
        ]
        if leadingVerbs.contains(first) {
            return true
        }

        if first == "go", words.dropFirst().first == "to" {
            return true
        }

        return false
    }

    static func sanitizeRevisionInstruction(_ text: String, commandWord: String) -> String {
        let token = normalizedCommandWord(commandWord)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !trimmed.isEmpty else {
            return trimmed
        }

        let withoutCommandWord = removingStandaloneWord(token, from: trimmed)
        let collapsed = withoutCommandWord
            .split { $0.isWhitespace }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return deduplicatingRepeatedInstruction(collapsed)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    static func removeTrailingCommandWord(from text: String, commandWord: String) -> String {
        let token = normalizedCommandWord(commandWord)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !trimmed.isEmpty else {
            return trimmed
        }

        var words = trimmed.split { $0.isWhitespace }.map(String.init)
        guard let last = words.last,
              normalizedWords(in: last) == [token]
        else {
            return trimmed
        }

        words.removeLast()
        return words
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func result(
        text: String,
        action: DictationAction,
        usedCommand: Bool,
        requestedMode: DictationMode? = nil,
        wantsSelectionRewrite: Bool = false,
        wantsLastInsertRevision: Bool = false,
        allowsLastInsertRevisionFallback: Bool = false
    ) -> DictationCommandResult {
        DictationCommandResult(
            text: text,
            action: action,
            usedCommand: usedCommand,
            requestedMode: requestedMode,
            wantsSelectionRewrite: wantsSelectionRewrite,
            wantsLastInsertRevision: wantsLastInsertRevision,
            allowsLastInsertRevisionFallback: allowsLastInsertRevisionFallback
        )
    }

    private static func rewriteFeedbackTitle(for mode: DictationMode?) -> String {
        switch mode {
        case .polished:
            return "Polish rewrite"
        case .bullets:
            return "Bullet rewrite"
        case .emailReply:
            return "Reply rewrite"
        case .codeComment:
            return "Code rewrite"
        case .rewriteSelection:
            return "Rewrite selection"
        case .automatic, .raw:
            return "Rewrite"
        case nil:
            return "Rewrite"
        }
    }

    private static func hasSuffix(_ suffix: [String], in text: String) -> Bool {
        let words = normalizedWords(in: text)
        guard words.count >= suffix.count else { return false }
        return Array(words.suffix(suffix.count)) == suffix
    }

    private static func removingSuffix(_ wordCount: Int, from text: String) -> String {
        let words = text.split { $0.isWhitespace }
        guard words.count > wordCount else { return "" }
        return words.dropLast(wordCount)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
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

    private static func matchingSnippet(
        in text: String,
        commandWord token: String,
        snippets: [VoiceSnippet]
    ) -> VoiceSnippet? {
        guard !token.isEmpty else { return nil }
        let words = normalizedWords(in: text)
        guard words.last == token else { return nil }

        for snippet in snippets {
            let triggerWords = normalizedWords(in: snippet.trigger)
            guard !triggerWords.isEmpty,
                  words.count == triggerWords.count + 1,
                  Array(words.dropLast()) == triggerWords,
                  !snippet.expansion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                continue
            }
            return snippet
        }
        return nil
    }

    private static func removingStandaloneWord(_ word: String, from text: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: word)
        let pattern = #"(?i)(?<![A-Za-z0-9])"# + escaped + #"(?![A-Za-z0-9])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(
            in: text,
            range: range,
            withTemplate: " "
        )
    }

    private static func deduplicatingRepeatedInstruction(_ text: String) -> String {
        let words = text.split { $0.isWhitespace }.map(String.init)
        guard words.count >= 4, words.count.isMultiple(of: 2) else {
            return text
        }

        let midpoint = words.count / 2
        let left = words[..<midpoint].map(normalizedComparisonWord)
        let right = words[midpoint...].map(normalizedComparisonWord)
        guard left == Array(right) else {
            return text
        }

        return words[..<midpoint].joined(separator: " ")
    }

    private static func normalizedComparisonWord(_ word: String) -> String {
        word.lowercased()
            .trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    }
}
