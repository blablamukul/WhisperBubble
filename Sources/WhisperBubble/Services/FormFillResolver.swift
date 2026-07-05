import Foundation

struct FormFillCandidate: Equatable {
    let id: Int
    let label: String
    let role: String
    let valuePreview: String?
    let associatedLabels: [String]
    let isSettable: Bool
}

enum FormFillResolver {
    static func resolve(
        _ fields: [FormFillAssignment],
        candidates: [FormFillCandidate]
    ) -> [FormFillAssignment] {
        let candidateByID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
        var usedIDs = Set<Int>()

        return fields.map { assignment in
            if let candidate = candidateByID[assignment.fieldID],
               canFill(candidate),
               !usedIDs.contains(candidate.id) {
                usedIDs.insert(candidate.id)
                return assignment
            }

            if let candidate = bestCandidate(for: assignment.label, candidates: candidates, excluding: usedIDs),
               canFill(candidate) {
                usedIDs.insert(candidate.id)
                return FormFillAssignment(
                    fieldID: candidate.id,
                    label: assignment.label,
                    value: assignment.value
                )
            }

            return FormFillAssignment(
                fieldID: 0,
                label: assignment.label,
                value: assignment.value
            )
        }
    }

    static func canFill(_ candidate: FormFillCandidate) -> Bool {
        candidate.isSettable
            || candidate.role == "AXPopUpButton"
            || candidate.role == "AXComboBox"
            || candidate.role == "AXCheckBox"
            || candidate.role == "AXRadioButton"
    }

    static func bestCandidate(
        for assignmentLabel: String,
        candidates: [FormFillCandidate],
        excluding usedIDs: Set<Int> = []
    ) -> FormFillCandidate? {
        let scored = candidates
            .filter { !usedIDs.contains($0.id) }
            .map { candidate in
                (candidate: candidate, score: labelScore(assignmentLabel, candidate: candidate))
            }
            .filter { $0.score >= 0.55 }
            .sorted { lhs, rhs in
                if lhs.score == rhs.score {
                    return lhs.candidate.id < rhs.candidate.id
                }
                return lhs.score > rhs.score
            }

        guard let best = scored.first else { return nil }
        if scored.count > 1, scored[1].score == best.score {
            return nil
        }
        return best.candidate
    }

    static func labelScore(_ assignmentLabel: String, candidate: FormFillCandidate) -> Double {
        let requestedTokens = normalizedTokens(assignmentLabel)
        let candidateText = ([candidate.label] + candidate.associatedLabels).joined(separator: " ")
        let candidateTokens = normalizedTokens(candidateText)
        guard !requestedTokens.isEmpty, !candidateTokens.isEmpty else { return 0 }

        let overlap = requestedTokens.intersection(candidateTokens).count
        var score = Double(overlap) / Double(requestedTokens.count)

        let requestedPhrase = normalizedPhrase(assignmentLabel)
        let candidatePhrase = normalizedPhrase(candidateText)
        if !requestedPhrase.isEmpty,
           !candidatePhrase.isEmpty,
           (candidatePhrase.contains(requestedPhrase) || requestedPhrase.contains(candidatePhrase)) {
            score = max(score, 0.95)
        }

        if let firstNearby = candidate.associatedLabels.first,
           normalizedTokens(firstNearby).isSuperset(of: requestedTokens) {
            score += 0.25
        } else if candidate.associatedLabels.contains(where: {
            normalizedTokens($0).isSuperset(of: requestedTokens)
        }) {
            score += 0.08
        }

        if candidate.role == "AXPopUpButton" || candidate.role == "AXComboBox" {
            let valueTokens = normalizedTokens(candidate.valuePreview ?? "")
            if !valueTokens.isDisjoint(with: requestedTokens) {
                score += 0.12
            }
        }

        return score
    }

    static func normalizedTokens(_ text: String) -> Set<String> {
        let stopwords: Set<String> = [
            "field", "text", "input", "value", "required", "optional",
            "enter", "type", "axtextfield", "axtextarea", "axcombobox",
            "axpopupbutton", "dropdown", "drop", "down", "combo", "box"
        ]

        return Set(
            normalizedPhrase(text)
                .split(separator: " ")
                .map(String.init)
                .filter { $0.count > 1 && !stopwords.contains($0) }
        )
    }

    static func normalizedPhrase(_ text: String) -> String {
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
}

extension FormFillCandidate {
    init(_ candidate: AccessibleFormFieldCandidate) {
        self.init(
            id: candidate.id,
            label: candidate.label,
            role: candidate.role,
            valuePreview: candidate.valuePreview,
            associatedLabels: candidate.associatedLabels,
            isSettable: candidate.isSettable
        )
    }
}
