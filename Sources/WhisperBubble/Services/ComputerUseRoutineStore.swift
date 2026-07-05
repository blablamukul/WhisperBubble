import Foundation

struct ComputerUseRoutine: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var goal: String
    var appName: String?
    var bundleIdentifier: String?
    var planTrace: [String]
    var successfulTurnCount: Int?
    var createdAt: Date
    var updatedAt: Date
    var lastRunAt: Date?

    var promptHint: String {
        var lines = [
            "Saved routine: \(name)",
            "Original goal: \(goal)"
        ]
        if let appName, !appName.isEmpty {
            lines.append("Original app: \(appName)")
        }
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            lines.append("Original bundle: \(bundleIdentifier)")
        }
        if let successfulTurnCount {
            lines.append("Successful turn count: \(successfulTurnCount)")
        }
        if !planTrace.isEmpty {
            lines.append("Successful trace:")
            lines.append(contentsOf: planTrace.prefix(12).map { "- \($0)" })
        }
        lines.append("Use this as a strong prior only. Observe and verify the current app state before every action.")
        return lines.joined(separator: "\n")
    }
}

struct ComputerUseRoutineDraft: Equatable {
    let suggestedName: String
    let goal: String
    let appName: String?
    let bundleIdentifier: String?
    let planTrace: [String]
    let successfulTurnCount: Int?
}

enum ComputerUseRoutineMatcher {
    static func requestedName(
        transcript: String,
        commandWord: String
    ) -> String? {
        let cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = normalized(commandWord)
        guard !cleaned.isEmpty, !token.isEmpty else { return nil }

        let words = cleaned.split { $0.isWhitespace }.map(String.init)
        let normalizedWords = words.map(normalized)
        guard normalizedWords.count >= 3,
              normalizedWords.last == token,
              normalizedWords.first == "run" || normalizedWords.first == "routine"
        else {
            return nil
        }

        let nameWords = words.dropFirst().dropLast()
        let name = nameWords.joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    static func match(
        transcript: String,
        commandWord: String,
        routines: [ComputerUseRoutine]
    ) -> ComputerUseRoutine? {
        guard let requested = requestedName(transcript: transcript, commandWord: commandWord) else {
            return nil
        }
        let requestedKey = normalizedPhrase(requested)
        return routines.first {
            normalizedPhrase($0.name) == requestedKey
        }
    }

    static func suggestedName(from value: String) -> String {
        let cleaned = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        guard !cleaned.isEmpty else { return "Routine" }
        if cleaned.count <= 42 {
            return cleaned
        }
        return String(cleaned.prefix(39)).trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }

    private static func normalized(_ value: String) -> String {
        normalizedPhrase(value)
            .split(separator: " ")
            .first
            .map(String.init) ?? ""
    }

    private static func normalizedPhrase(_ value: String) -> String {
        let scalars = value.lowercased().unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(scalars)
            .split(separator: " ")
            .joined(separator: " ")
    }
}

final class ComputerUseRoutineStore: @unchecked Sendable {
    static let shared = ComputerUseRoutineStore()

    private let lock = NSLock()
    private let fileURL: URL

    init(fileURL: URL = ComputerUseRoutineStore.defaultFileURL) {
        self.fileURL = fileURL
    }

    func load() -> [ComputerUseRoutine] {
        lock.lock()
        defer { lock.unlock() }

        guard let data = try? Data(contentsOf: fileURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ComputerUseRoutine].self, from: data)) ?? []
    }

    @discardableResult
    func save(_ draft: ComputerUseRoutineDraft) -> ComputerUseRoutine {
        lock.lock()
        var routines = loadUnlocked()
        let now = Date()
        let routine = ComputerUseRoutine(
            id: UUID(),
            name: uniqueName(draft.suggestedName, existing: routines.map(\.name)),
            goal: draft.goal,
            appName: draft.appName,
            bundleIdentifier: draft.bundleIdentifier,
            planTrace: Array(draft.planTrace.prefix(20)),
            successfulTurnCount: draft.successfulTurnCount,
            createdAt: now,
            updatedAt: now,
            lastRunAt: nil
        )
        routines.insert(routine, at: 0)
        saveUnlocked(routines)
        lock.unlock()
        return routine
    }

    func rename(id: UUID, to name: String) {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        lock.lock()
        var routines = loadUnlocked()
        guard let index = routines.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        let existingNames = routines.enumerated()
            .filter { $0.offset != index }
            .map(\.element.name)
        routines[index].name = uniqueName(cleaned, existing: existingNames)
        routines[index].updatedAt = Date()
        saveUnlocked(routines)
        lock.unlock()
    }

    func delete(id: UUID) {
        lock.lock()
        var routines = loadUnlocked()
        routines.removeAll { $0.id == id }
        saveUnlocked(routines)
        lock.unlock()
    }

    func markRun(id: UUID) {
        lock.lock()
        var routines = loadUnlocked()
        guard let index = routines.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        routines[index].lastRunAt = Date()
        routines[index].updatedAt = Date()
        saveUnlocked(routines)
        lock.unlock()
    }

    private func loadUnlocked() -> [ComputerUseRoutine] {
        guard let data = try? Data(contentsOf: fileURL) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ComputerUseRoutine].self, from: data)) ?? []
    }

    private func saveUnlocked(_ routines: [ComputerUseRoutine]) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(routines).write(to: fileURL, options: .atomic)
        } catch {
            // Routines are local convenience state; failures should not affect dictation.
        }
    }

    private func uniqueName(_ name: String, existing: [String]) -> String {
        let base = ComputerUseRoutineMatcher.suggestedName(from: name)
        let existingKeys = Set(existing.map { $0.lowercased() })
        guard existingKeys.contains(base.lowercased()) else { return base }

        for index in 2...99 {
            let candidate = "\(base) \(index)"
            if !existingKeys.contains(candidate.lowercased()) {
                return candidate
            }
        }
        return "\(base) \(UUID().uuidString.prefix(4))"
    }

    static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("com.mukul.WhisperBubble", isDirectory: true)
            .appendingPathComponent("ComputerUseRoutines", isDirectory: true)
            .appendingPathComponent("routines.json")
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("WhisperBubble-routines.json")
    }
}
