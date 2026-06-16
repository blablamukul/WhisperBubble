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

enum DictationCommandParser {
    static func parse(
        _ transcript: String,
        commandsEnabled: Bool,
        commandWord: String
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
                word.lowercased()
                    .trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            }
            .filter { !$0.isEmpty }
    }

    private static func normalizedCommandWord(_ text: String) -> String {
        normalizedWords(in: text).first ?? ""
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
