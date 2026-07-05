import Foundation

struct PersonalVocabularyTerm: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var value: String
}

struct TextReplacementRule: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var trigger: String
    var replacement: String
}

struct VoiceSnippet: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var trigger: String
    var expansion: String
}

struct AppDictationProfileOverride: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var bundleIdentifier: String
    var defaultMode: DictationMode?
    var rewriteStyleHint: String
    var neverRewrite: Bool
}

struct PersonalizationSettings: Codable, Equatable {
    var vocabulary: [PersonalVocabularyTerm] = []
    var replacements: [TextReplacementRule] = []
    var snippets: [VoiceSnippet] = []
    var appProfiles: [AppDictationProfileOverride] = []

    static let empty = PersonalizationSettings()

    mutating func updateVocabularyTerm(_ term: PersonalVocabularyTerm, value: String) {
        guard let index = vocabulary.firstIndex(where: { $0.id == term.id }) else { return }
        vocabulary[index].value = value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func updateReplacement(
        _ rule: TextReplacementRule,
        trigger: String,
        replacement: String
    ) {
        guard let index = replacements.firstIndex(where: { $0.id == rule.id }) else { return }
        replacements[index].trigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        replacements[index].replacement = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func updateSnippet(
        _ snippet: VoiceSnippet,
        trigger: String,
        expansion: String
    ) {
        guard let index = snippets.firstIndex(where: { $0.id == snippet.id }) else { return }
        snippets[index].trigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        snippets[index].expansion = expansion.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    mutating func updateAppProfileOverride(
        _ override: AppDictationProfileOverride,
        bundleIdentifier: String,
        defaultMode: DictationMode?,
        rewriteStyleHint: String,
        neverRewrite: Bool
    ) {
        guard appProfiles.contains(where: { $0.id == override.id }) else { return }
        let cleanedBundle = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        appProfiles.removeAll {
            $0.id != override.id
                && $0.bundleIdentifier.caseInsensitiveCompare(cleanedBundle) == .orderedSame
        }
        guard let updatedIndex = appProfiles.firstIndex(where: { $0.id == override.id }) else { return }
        appProfiles[updatedIndex].bundleIdentifier = cleanedBundle
        appProfiles[updatedIndex].defaultMode = defaultMode
        appProfiles[updatedIndex].rewriteStyleHint = rewriteStyleHint.trimmingCharacters(in: .whitespacesAndNewlines)
        appProfiles[updatedIndex].neverRewrite = neverRewrite
    }
}

enum PersonalizationSettingsStore {
    private static let fileURL: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("com.mukul.WhisperBubble", isDirectory: true)
            .appendingPathComponent("Personalization", isDirectory: true)
            .appendingPathComponent("personalization.json")
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("WhisperBubble-personalization.json")
    }()

    static func load() -> PersonalizationSettings {
        guard let data = try? Data(contentsOf: fileURL) else {
            return .empty
        }
        let decoder = JSONDecoder()
        return (try? decoder.decode(PersonalizationSettings.self, from: data)) ?? .empty
    }

    static func save(_ settings: PersonalizationSettings) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(settings).write(to: fileURL, options: .atomic)
        } catch {
            // Personalization is optional; never interrupt dictation for a settings write.
        }
    }
}

enum TranscriptPersonalization {
    static func applyReplacements(
        to transcript: String,
        commandWord: String,
        rules: [TextReplacementRule]
    ) -> String {
        guard !rules.isEmpty else { return transcript }
        let suffixRange = protectedCommandSuffixRange(in: transcript, commandWord: commandWord)
        let editableEnd = suffixRange?.lowerBound ?? transcript.endIndex
        var editable = String(transcript[..<editableEnd])
        let suffix = suffixRange.map { String(transcript[$0]) } ?? ""

        for rule in rules {
            let trigger = rule.trigger.trimmingCharacters(in: .whitespacesAndNewlines)
            let replacement = rule.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trigger.isEmpty, !replacement.isEmpty else { continue }
            editable = replaceWholeWords(trigger, with: replacement, in: editable)
        }

        return editable + suffix
    }

    private static func replaceWholeWords(_ trigger: String, with replacement: String, in text: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: trigger)
        let pattern = #"(?i)(?<![A-Za-z0-9])"# + escaped + #"(?![A-Za-z0-9])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
    }

    private static func protectedCommandSuffixRange(in text: String, commandWord: String) -> Range<String.Index>? {
        let token = normalizedWords(in: commandWord).first ?? ""
        guard !token.isEmpty else { return nil }
        let words = text.split { $0.isWhitespace }
        guard let last = words.last,
              normalizedWords(in: String(last)) == [token]
        else {
            return nil
        }

        let start = last.startIndex
        return start..<text.endIndex
    }

    private static func normalizedWords(in text: String) -> [String] {
        text.split { $0.isWhitespace }
            .map {
                $0.lowercased()
                    .trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            }
            .filter { !$0.isEmpty }
    }
}
