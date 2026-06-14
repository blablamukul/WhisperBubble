import Foundation

enum DictationAction: Equatable {
    case insert
    case insertAndSubmit
    case copyOnly
    case cancelToClipboard
    case undoLastInsert

    var statusLabel: String {
        switch self {
        case .insert:
            "Inserted"
        case .insertAndSubmit:
            "Inserted"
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

        let commandPatterns: [([String], DictationAction)] = [
            (["enter", token], .insertAndSubmit),
            (["send", token], .insertAndSubmit),
            (["submit", token], .insertAndSubmit),
            (["return", token], .insertAndSubmit),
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
            return result(
                text: removingSuffix(words.count, from: trimmed),
                action: action,
                usedCommand: true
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
            return result(
                text: textWithoutToken,
                action: .insert,
                usedCommand: true,
                wantsSelectionRewrite: looksLikeSelectionRewriteInstruction(textWithoutToken)
            )
        }

        return result(
            text: trimmed,
            action: .insert,
            usedCommand: false,
            wantsSelectionRewrite: looksLikeSelectionRewriteInstruction(trimmed)
        )
    }

    static func looksLikeSelectionRewriteInstruction(_ text: String) -> Bool {
        let words = normalizedWords(in: text)
        guard let first = words.first else { return false }
        let leadingVerbs: Set<String> = [
            "make", "rewrite", "rephrase", "shorten", "expand", "summarize",
            "turn", "convert", "change", "fix", "improve", "polish", "clean",
            "simplify", "sweeten", "warm", "soften"
        ]
        guard leadingVerbs.contains(first) else { return false }
        return words.contains("this")
            || words.contains("that")
            || words.contains("selected")
            || words.contains("selection")
            || words.contains("text")
    }

    private static func result(
        text: String,
        action: DictationAction,
        usedCommand: Bool,
        requestedMode: DictationMode? = nil,
        wantsSelectionRewrite: Bool = false
    ) -> DictationCommandResult {
        DictationCommandResult(
            text: text,
            action: action,
            usedCommand: usedCommand,
            requestedMode: requestedMode,
            wantsSelectionRewrite: wantsSelectionRewrite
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
}
