import Foundation

enum ComputerUseLocalShortcut {
    static func navigationURL(from instruction: String) -> URL? {
        let normalized = instruction
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

        let pattern = #"(?i)^\s*(?:go\s+to|navigate\s+to|open)\s+(.+?)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: normalized,
                range: NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
              ),
              match.numberOfRanges == 2,
              let urlRange = Range(match.range(at: 1), in: normalized)
        else {
            return nil
        }

        let rawTarget = String(normalized[urlRange])
            .replacingOccurrences(of: " dot ", with: ".")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard rawTarget.contains(".") || rawTarget.lowercased().hasPrefix("localhost") else {
            return nil
        }

        let urlString = rawTarget.contains("://") ? rawTarget : "https://\(rawTarget)"
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme)
        else {
            return nil
        }
        return url
    }
}
