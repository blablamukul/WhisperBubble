import Foundation

enum ComputerUsePlanRepair {
    static func repairedSteps(
        for steps: [ComputerUseStep],
        rawTranscript: String,
        visibleControls: [ComputerUseControlDescriptor]
    ) -> [ComputerUseStep] {
        let controls = visibleControls.filter(\.hasUsableFrame)
        guard !controls.isEmpty else { return steps }

        let cleanedTranscript = cleanedInstruction(rawTranscript)

        if let intent = selectionIntent(from: cleanedTranscript),
           let target = bestControl(
            for: intent.field,
            in: controls,
            preferredRoles: selectorRoles
           ) {
            return [
                ComputerUseStep(
                    action: "select",
                    controlID: target.id,
                    label: target.displayLabel,
                    value: intent.value,
                    key: "",
                    direction: ""
                )
            ]
        }

        if let intent = typeIntent(from: cleanedTranscript),
           let target = bestControl(
            for: intent.field,
            in: controls,
            preferredRoles: textEntryRoles
           ) {
            return [
                ComputerUseStep(
                    action: intent.value.isEmpty ? "focus" : "type",
                    controlID: target.id,
                    label: target.displayLabel,
                    value: intent.value,
                    key: "",
                    direction: ""
                )
            ]
        }

        if let intent = openOrClickIntent(from: cleanedTranscript),
           let target = bestControl(
            for: intent.target,
            in: controls,
            preferredRoles: intent.prefersSelector ? selectorRoles : []
           ) {
            return [
                ComputerUseStep(
                    action: "click",
                    controlID: target.id,
                    label: target.displayLabel,
                    value: "",
                    key: "",
                    direction: ""
                )
            ]
        }

        return steps.map { step in
            repairUntargetedStep(step, transcript: cleanedTranscript, controls: controls)
        }
    }

    private static func repairUntargetedStep(
        _ step: ComputerUseStep,
        transcript: String,
        controls: [ComputerUseControlDescriptor]
    ) -> ComputerUseStep {
        if step.action == "select",
           step.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let explicitTarget = step.controlID > 0
                ? controls.first(where: { $0.id == step.controlID })
                : nil
            guard let target = explicitTarget ?? bestControl(
                for: step.label.nilIfEmpty ?? transcript,
                in: controls,
                preferredRoles: selectorRoles
            ) else {
                return step
            }
            return ComputerUseStep(
                action: "click",
                controlID: target.id,
                label: target.displayLabel,
                value: "",
                key: "",
                direction: ""
            )
        }

        guard step.controlID == 0 else { return step }

        let preferredRoles: Set<String>
        switch step.action {
        case "type", "focus":
            preferredRoles = textEntryRoles
        case "select":
            preferredRoles = selectorRoles
        case "click", "check", "uncheck", "toggle":
            preferredRoles = []
        default:
            return step
        }

        let targetText = step.label.nilIfEmpty ?? transcript
        guard let target = bestControl(
            for: targetText,
            in: controls,
            preferredRoles: preferredRoles
        ) else {
            return step
        }

        return ComputerUseStep(
            action: step.action,
            controlID: target.id,
            label: target.displayLabel,
            value: step.value,
            key: step.key,
            direction: step.direction
        )
    }

    private static func selectionIntent(from transcript: String) -> (field: String, value: String)? {
        let patterns = [
            #"(?:select|choose|pick|set)\s+(.+?)\s+(?:from|in|inside|on)\s+(?:the\s+)?(.+?)(?:\s+(?:dropdown|drop down|menu|field|select|box))?$"#,
            #"open\s+(?:the\s+)?(.+?)(?:\s+(?:dropdown|drop down|menu|select|field))?\s+and\s+(?:select|choose|pick|set)\s+(.+)$"#,
            #"(.+?)(?:\s+(?:dropdown|drop down|menu|select|field))?\s+and\s+(?:select|choose|pick|set)\s+(.+)$"#
        ]

        for (index, pattern) in patterns.enumerated() {
            guard let match = firstMatch(pattern, in: transcript) else { continue }
            let first = cleanedPhrase(match[0])
            let second = cleanedPhrase(match[1])
            guard !first.isEmpty, !second.isEmpty else { continue }

            if index == 0 {
                return (field: second, value: first)
            }
            return (field: first, value: second)
        }

        return nil
    }

    private static func typeIntent(from transcript: String) -> (field: String, value: String)? {
        let patterns = [
            #"focus\s+(?:on\s+)?(.+?)\s+(?:and\s+)?(?:write|type|enter|fill)\s+(.+)$"#,
            #"(?:write|type|enter|fill)\s+(.+?)\s+(?:in|into|on|for)\s+(?:the\s+)?(.+?)(?:\s+(?:field|input|box))?$"#,
            #"focus\s+(?:on\s+)?(.+?)(?:\s+(?:field|input|box))?$"#
        ]

        for (index, pattern) in patterns.enumerated() {
            guard let match = firstMatch(pattern, in: transcript) else { continue }
            let first = cleanedPhrase(match[0])
            let second = index == 2 ? "" : cleanedPhrase(match[1])
            guard !first.isEmpty else { continue }

            if index == 1 {
                guard !second.isEmpty else { continue }
                return (field: second, value: first)
            }
            return (field: first, value: second)
        }

        return nil
    }

    private static func openOrClickIntent(from transcript: String) -> (target: String, prefersSelector: Bool)? {
        let patterns = [
            #"(?:open|click|press|tap|select|choose|pick)\s+(?:the\s+)?(.+?)(?:\s+(dropdown|drop down|menu|select))?$"#,
            #"(?:open|click|press|tap|select|choose|pick)\s+(?:the\s+)?(.+?)(?:\s+(button|field|input))?$"#
        ]

        for pattern in patterns {
            guard let match = firstMatch(pattern, in: transcript) else { continue }
            let target = cleanedPhrase(match[0])
            guard !target.isEmpty else { continue }
            let qualifier = match.count > 1 ? normalizedPhrase(match[1]) : ""
            let prefersSelector = ["dropdown", "drop down", "menu", "select"].contains(qualifier)
            return (target: target, prefersSelector: prefersSelector)
        }

        return nil
    }

    private static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive]
        ) else {
            return nil
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1
        else {
            return nil
        }

        return (1..<match.numberOfRanges).compactMap { index in
            let range = match.range(at: index)
            guard range.location != NSNotFound,
                  let stringRange = Range(range, in: text)
            else {
                return ""
            }
            return String(text[stringRange])
        }
    }

    private static func bestControl(
        for phrase: String,
        in controls: [ComputerUseControlDescriptor],
        preferredRoles: Set<String>
    ) -> ComputerUseControlDescriptor? {
        let scored = controls
            .map { control in
                (control: control, score: controlScore(phrase, control: control, preferredRoles: preferredRoles))
            }
            .filter { $0.score >= 0.5 }
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.control.id < rhs.control.id
                }
                return lhs.score > rhs.score
            }

        return scored.first?.control
    }

    private static func controlScore(
        _ phrase: String,
        control: ComputerUseControlDescriptor,
        preferredRoles: Set<String>
    ) -> Double {
        let requestedTokens = normalizedTokens(phrase)
        let controlText = ([control.label, control.role, control.valuePreview ?? ""] + control.nearbyText)
            .joined(separator: " ")
        let controlTokens = normalizedTokens(controlText)
        guard !requestedTokens.isEmpty, !controlTokens.isEmpty else { return 0 }

        let overlap = requestedTokens.intersection(controlTokens).count
        var score = Double(overlap) / Double(requestedTokens.count)

        let requestedPhrase = normalizedPhrase(phrase)
        let controlPhrase = normalizedPhrase(controlText)
        if !requestedPhrase.isEmpty,
           !controlPhrase.isEmpty,
           (controlPhrase.contains(requestedPhrase) || requestedPhrase.contains(controlPhrase)) {
            score = max(score, 0.95)
        }

        if preferredRoles.contains(control.role) {
            score += 0.3
        } else if !preferredRoles.isEmpty {
            score -= 0.18
        }

        if let firstNearby = control.nearbyText.first,
           normalizedTokens(firstNearby).isSuperset(of: requestedTokens) {
            score += 0.35
        } else if control.nearbyText.contains(where: {
            normalizedTokens($0).isSuperset(of: requestedTokens)
        }) {
            score += 0.12
        }

        if normalizedTokens(control.label).isSuperset(of: requestedTokens) {
            score += 0.18
        }

        if control.isZeroSized {
            score -= 1
        }

        return score
    }

    private static func cleanedInstruction(_ text: String) -> String {
        var cleaned = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let suffixPattern = #"\s*(?:(?:computer|control|action|act|agent|form)\s+)?bubble\.?\s*$"#
        cleaned = cleaned.replacingOccurrences(
            of: suffixPattern,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private static func cleanedPhrase(_ text: String) -> String {
        var cleaned = cleanedInstruction(text)
        let removable = [
            "the",
            "dropdown",
            "drop down",
            "menu",
            "field",
            "input",
            "box",
            "select"
        ]
        for word in removable {
            cleaned = cleaned.replacingOccurrences(
                of: #"(?i)\b\#(NSRegularExpression.escapedPattern(for: word))\b"#,
                with: "",
                options: .regularExpression
            )
        }
        return cleaned
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private static func normalizedTokens(_ text: String) -> Set<String> {
        let stopwords: Set<String> = [
            "the", "a", "an", "button", "field", "text", "input", "value",
            "required", "optional", "select", "choose", "click", "press",
            "open", "type", "write", "focus", "dropdown", "drop", "down",
            "menu", "item", "box", "control", "focused", "axbutton",
            "axtextfield", "axtextarea", "axcombobox", "axpopupbutton",
            "axmenuitem", "axrow", "axcell"
        ]

        return Set(
            normalizedPhrase(text)
                .split(separator: " ")
                .map(String.init)
                .filter { $0.count > 1 && !stopwords.contains($0) }
        )
    }

    private static func normalizedPhrase(_ text: String) -> String {
        let normalized = text.lowercased()
            .replacingOccurrences(of: "e-mail", with: "email")
            .replacingOccurrences(of: "e mail", with: "email")
        let scalars = normalized.unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(scalars)
            .split(separator: " ")
            .joined(separator: " ")
    }

    private static let textEntryRoles: Set<String> = [
        "AXTextArea",
        "AXTextField",
        "AXComboBox"
    ]

    private static let selectorRoles: Set<String> = [
        "AXPopUpButton",
        "AXComboBox",
        "AXMenuButton",
        "AXList"
    ]
}

private extension ComputerUseControlDescriptor {
    var displayLabel: String {
        if !label.isEmpty, !label.hasPrefix("AX") {
            return label
        }
        if let nearby = nearbyText.first, !nearby.isEmpty {
            return nearby
        }
        if let valuePreview, !valuePreview.isEmpty {
            return valuePreview
        }
        return label
    }

    var hasUsableFrame: Bool {
        !isZeroSized
    }

    var isZeroSized: Bool {
        guard let frameDescription,
              let size = frameSize(from: frameDescription)
        else {
            return false
        }
        return size.width <= 0 || size.height <= 0
    }

    private func frameSize(from frameDescription: String) -> (width: Int, height: Int)? {
        guard let regex = try? NSRegularExpression(pattern: #"w:(-?\d+)\s+h:(-?\d+)"#) else {
            return nil
        }
        let range = NSRange(frameDescription.startIndex..<frameDescription.endIndex, in: frameDescription)
        guard let match = regex.firstMatch(in: frameDescription, range: range),
              match.numberOfRanges == 3,
              let widthRange = Range(match.range(at: 1), in: frameDescription),
              let heightRange = Range(match.range(at: 2), in: frameDescription),
              let width = Int(frameDescription[widthRange]),
              let height = Int(frameDescription[heightRange])
        else {
            return nil
        }
        return (width, height)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
