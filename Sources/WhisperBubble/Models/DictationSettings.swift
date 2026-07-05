import Foundation

enum DictationMode: String, CaseIterable, Identifiable, Codable {
    case automatic
    case raw
    case polished
    case bullets
    case emailReply
    case codeComment
    case rewriteSelection

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic:
            "Auto"
        case .raw:
            "Raw"
        case .polished:
            "Polished"
        case .bullets:
            "Bullets"
        case .emailReply:
            "Email"
        case .codeComment:
            "Code"
        case .rewriteSelection:
            "Selection"
        }
    }

    var needsRewrite: Bool {
        switch self {
        case .automatic, .raw:
            false
        case .polished, .bullets, .emailReply, .codeComment, .rewriteSelection:
            true
        }
    }

    var promptInstruction: String {
        switch self {
        case .automatic:
            "Infer whether the text should be raw or rewritten from the user's spoken instruction."
        case .raw:
            "Return the transcript exactly as usable dictated text."
        case .polished:
            "Rewrite the dictated text into clear, natural prose. Keep the user's meaning, names, dates, and facts unchanged."
        case .bullets:
            "Rewrite the dictated text as concise bullet points. Keep concrete details intact."
        case .emailReply:
            "Rewrite the dictated text as a concise, warm, professional message or email reply."
        case .codeComment:
            "Rewrite the dictated text as a concise code comment or developer note. Do not add code unless the user clearly asked for code."
        case .rewriteSelection:
            "Apply the spoken instruction to the selected text. Return only the replacement text."
        }
    }
}

enum TranscriptionLanguage: String, CaseIterable, Identifiable {
    case automatic
    case english
    case hindi
    case spanish
    case custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic:
            "Auto"
        case .english:
            "English"
        case .hindi:
            "Hindi"
        case .spanish:
            "Spanish"
        case .custom:
            "Custom"
        }
    }

    func languageCode(customCode: String) -> String? {
        switch self {
        case .automatic:
            nil
        case .english:
            "en"
        case .hindi:
            "hi"
        case .spanish:
            "es"
        case .custom:
            customCode.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
    }
}

enum DictationSettingsStore {
    static let defaultCommandWord = "bubble"

    private static let modeKey = "WhisperBubble.dictation.mode"
    private static let voiceCommandsKey = "WhisperBubble.dictation.voiceCommands"
    private static let commandWordKey = "WhisperBubble.dictation.commandWord"
    private static let languageKey = "WhisperBubble.dictation.language"
    private static let customLanguageKey = "WhisperBubble.dictation.customLanguage"
    private static let historyEnabledKey = "WhisperBubble.dictation.historyEnabled"
    private static let soundCuesEnabledKey = "WhisperBubble.dictation.soundCuesEnabled"
    private static let handsFreeSilenceDurationKey = "WhisperBubble.dictation.handsFreeSilenceDuration"
    private static let handsFreeSilenceThresholdKey = "WhisperBubble.dictation.handsFreeSilenceThreshold"
    private static let setupDismissedKey = "WhisperBubble.setup.dismissed"
    private static let tutorialDismissedKey = "WhisperBubble.tutorial.dismissed"

    static func loadMode() -> DictationMode {
        let value = UserDefaults.standard.string(forKey: modeKey) ?? DictationMode.automatic.rawValue
        return DictationMode(rawValue: value) ?? .automatic
    }

    static func saveMode(_ mode: DictationMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: modeKey)
    }

    static func loadVoiceCommandsEnabled() -> Bool {
        guard UserDefaults.standard.object(forKey: voiceCommandsKey) != nil else {
            return true
        }
        return UserDefaults.standard.bool(forKey: voiceCommandsKey)
    }

    static func saveVoiceCommandsEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: voiceCommandsKey)
    }

    static func loadCommandWord() -> String {
        UserDefaults.standard.string(forKey: commandWordKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
            ?? defaultCommandWord
    }

    static func saveCommandWord(_ word: String) {
        let cleaned = word.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(cleaned.isEmpty ? defaultCommandWord : cleaned, forKey: commandWordKey)
    }

    static func loadLanguage() -> TranscriptionLanguage {
        let value = UserDefaults.standard.string(forKey: languageKey) ?? TranscriptionLanguage.automatic.rawValue
        return TranscriptionLanguage(rawValue: value) ?? .automatic
    }

    static func saveLanguage(_ language: TranscriptionLanguage) {
        UserDefaults.standard.set(language.rawValue, forKey: languageKey)
    }

    static func loadCustomLanguageCode() -> String {
        UserDefaults.standard.string(forKey: customLanguageKey) ?? ""
    }

    static func saveCustomLanguageCode(_ code: String) {
        UserDefaults.standard.set(code, forKey: customLanguageKey)
    }

    static func loadHistoryEnabled() -> Bool {
        guard UserDefaults.standard.object(forKey: historyEnabledKey) != nil else {
            return true
        }
        return UserDefaults.standard.bool(forKey: historyEnabledKey)
    }

    static func saveHistoryEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: historyEnabledKey)
    }

    static func loadSoundCuesEnabled() -> Bool {
        guard UserDefaults.standard.object(forKey: soundCuesEnabledKey) != nil else {
            return true
        }
        return UserDefaults.standard.bool(forKey: soundCuesEnabledKey)
    }

    static func saveSoundCuesEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: soundCuesEnabledKey)
    }

    static func loadHandsFreeSilenceDuration() -> Double {
        guard UserDefaults.standard.object(forKey: handsFreeSilenceDurationKey) != nil else {
            return 2.5
        }
        return max(1.0, min(8.0, UserDefaults.standard.double(forKey: handsFreeSilenceDurationKey)))
    }

    static func saveHandsFreeSilenceDuration(_ duration: Double) {
        UserDefaults.standard.set(max(1.0, min(8.0, duration)), forKey: handsFreeSilenceDurationKey)
    }

    static func loadHandsFreeSilenceThreshold() -> Double {
        guard UserDefaults.standard.object(forKey: handsFreeSilenceThresholdKey) != nil else {
            return 0.035
        }
        return max(0.005, min(0.2, UserDefaults.standard.double(forKey: handsFreeSilenceThresholdKey)))
    }

    static func saveHandsFreeSilenceThreshold(_ threshold: Double) {
        UserDefaults.standard.set(max(0.005, min(0.2, threshold)), forKey: handsFreeSilenceThresholdKey)
    }

    static func loadSetupDismissed() -> Bool {
        UserDefaults.standard.bool(forKey: setupDismissedKey)
    }

    static func saveSetupDismissed(_ dismissed: Bool) {
        UserDefaults.standard.set(dismissed, forKey: setupDismissedKey)
    }

    static func loadTutorialDismissed() -> Bool {
        UserDefaults.standard.bool(forKey: tutorialDismissedKey)
    }

    static func saveTutorialDismissed(_ dismissed: Bool) {
        UserDefaults.standard.set(dismissed, forKey: tutorialDismissedKey)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
