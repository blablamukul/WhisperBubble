import Foundation

enum ComputerUseResultKind: String, Codable, Equatable, CaseIterable {
    case none
    case confirmation
    case answer
    case artifact
}

struct ComputerUseResultItem: Equatable, Codable {
    let label: String
    let value: String

    var isEmpty: Bool {
        label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func dictionaryValue() -> [String: Any] {
        [
            "label": label,
            "value": value
        ]
    }

    static func fromJSON(_ object: [String: Any]) -> ComputerUseResultItem? {
        let label = ((object["label"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let value = ((object["value"] as? String)
            ?? (object["text"] as? String)
            ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let item = ComputerUseResultItem(label: label, value: value)
        return item.isEmpty ? nil : item
    }
}

struct ComputerUseResultPresentation: Equatable {
    let kind: ComputerUseResultKind
    let title: String
    let summary: String
    let items: [ComputerUseResultItem]
    let sourceAppName: String?
    let displaySpec: ComputerUseDisplaySpec?

    var isPersistent: Bool {
        displaySpec != nil || kind == .answer || kind == .artifact
    }

    var displayTitle: String {
        displaySpec?.title.nilIfBlank ?? title.nilIfBlank ?? (kind == .artifact ? "Result" : "Answer")
    }

    var displaySubtitle: String? {
        displaySpec?.subtitle.nilIfBlank
            ?? displaySpec?.source.nilIfBlank
            ?? displaySpec?.timestamp.nilIfBlank
    }

    var visibleItems: [ComputerUseResultItem] {
        Array(items.filter { !$0.isEmpty }.prefix(4))
    }

    var layoutUnits: Int {
        displaySpec?.layoutUnits ?? max(visibleItems.count * 2, 2)
    }

    var copyText: String {
        if let displaySpec,
           let text = displaySpec.copyText.nilIfBlank {
            return text
        }

        var lines: [String] = []
        if let title = displayTitle.nilIfBlank {
            lines.append(title)
        }
        if let summary = summary.nilIfBlank {
            lines.append(summary)
        }
        lines.append(contentsOf: visibleItems.map { item in
            if item.label.nilIfBlank == nil {
                return item.value
            }
            return "\(item.label): \(item.value)"
        })
        return lines.joined(separator: "\n")
    }

    static func fromAgentDecision(
        preferredKind: ComputerUseResultKind,
        title: String,
        summary: String,
        items: [ComputerUseResultItem],
        displaySpec: ComputerUseDisplaySpec?,
        goal: String,
        appName: String?
    ) -> ComputerUseResultPresentation {
        let cleanedSummary = summary.nilIfBlank ?? "Action complete"
        let filteredItems = items.filter { !$0.isEmpty }
        let resolvedKind: ComputerUseResultKind
        if preferredKind == .none {
            resolvedKind = displaySpec == nil
                ? inferredKind(goal: goal, summary: cleanedSummary, items: filteredItems)
                : .answer
        } else {
            resolvedKind = preferredKind
        }

        return ComputerUseResultPresentation(
            kind: resolvedKind,
            title: title.nilIfBlank ?? displaySpec?.title.nilIfBlank ?? derivedTitle(from: goal),
            summary: cleanedSummary,
            items: filteredItems,
            sourceAppName: appName?.nilIfBlank,
            displaySpec: displaySpec
        )
    }

    private static func inferredKind(
        goal: String,
        summary: String,
        items: [ComputerUseResultItem]
    ) -> ComputerUseResultKind {
        if !items.isEmpty {
            return .artifact
        }

        let normalizedGoal = goal.lowercased()
        let normalizedSummary = summary.lowercased()
        if isSimpleConfirmation(normalizedSummary) {
            return .confirmation
        }
        if informationGoalMarkers.contains(where: { normalizedGoal.contains($0) }) {
            return .answer
        }
        if normalizedSummary.contains("\n") || summary.count > 96 {
            return .answer
        }
        if normalizedSummary.contains("score") || looksLikeScore(summary) {
            return .answer
        }
        return .confirmation
    }

    private static func isSimpleConfirmation(_ normalizedSummary: String) -> Bool {
        let words = normalizedSummary.split { $0.isWhitespace || $0.isNewline }
        guard words.count <= 6 else { return false }
        return [
            "action complete",
            "done",
            "ready",
            "clicked",
            "opened",
            "selected",
            "sent",
            "submitted",
            "filled",
            "pressed",
            "scrolled"
        ].contains { normalizedSummary.hasPrefix($0) }
    }

    private static let informationGoalMarkers = [
        "what ",
        "who ",
        "when ",
        "where ",
        "why ",
        "how ",
        "latest",
        "score",
        "scores",
        "result",
        "results",
        "news",
        "summarize",
        "summary",
        "look up",
        "find",
        "search",
        "tell me",
        "show me"
    ]

    private static func looksLikeScore(_ value: String) -> Bool {
        let pattern = #"\b\d+\s*[-:]\s*\d+\b"#
        return value.range(of: pattern, options: .regularExpression) != nil
    }

    private static func derivedTitle(from goal: String) -> String {
        var cleaned = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercased = cleaned.lowercased()
        for suffix in [
            " computer bubble",
            " control bubble",
            " action bubble",
            " agent bubble",
            " act bubble",
            " bubble"
        ] where lowercased.hasSuffix(suffix) {
            cleaned.removeLast(suffix.count)
            break
        }

        cleaned = stripLeadingPromptPhrase(cleaned)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return "Computer Use Result"
        }
        if cleaned.count <= 54 {
            return cleaned
        }
        return String(cleaned.prefix(51)).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }

    private static func stripLeadingPromptPhrase(_ value: String) -> String {
        let phrases = [
            "tell me about ",
            "tell me ",
            "show me ",
            "look up ",
            "find ",
            "search for ",
            "what is ",
            "what are ",
            "what's "
        ]
        let lowercased = value.lowercased()
        for phrase in phrases where lowercased.hasPrefix(phrase) {
            return String(value.dropFirst(phrase.count))
        }
        return value
    }
}

private extension String {
    var nilIfBlank: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
