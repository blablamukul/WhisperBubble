import Foundation

enum TranscriptScriptRepair {
    static func shouldRepair(_ transcript: String, languageCode: String?) -> Bool {
        guard isEnglish(languageCode),
              containsDevanagari(in: transcript)
        else {
            return false
        }
        return true
    }

    static func containsDevanagari(in text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x0900...0x097F).contains(Int(scalar.value))
        }
    }

    private static func isEnglish(_ languageCode: String?) -> Bool {
        guard let languageCode else { return false }
        return languageCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("en")
    }
}
