import Foundation

enum DictationHistoryOutcome: String, Codable, Equatable, CaseIterable {
    case inserted
    case copied
    case failed
    case cancelled
}

struct DictationHistoryEntry: Codable, Equatable, Identifiable {
    let id: UUID
    let timestamp: Date
    let finalText: String
    let rawTranscript: String?
    let targetAppName: String?
    let targetBundleIdentifier: String?
    let actionLabel: String
    let outcome: DictationHistoryOutcome

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        finalText: String,
        rawTranscript: String?,
        targetAppName: String?,
        targetBundleIdentifier: String?,
        actionLabel: String,
        outcome: DictationHistoryOutcome
    ) {
        self.id = id
        self.timestamp = timestamp
        self.finalText = finalText
        self.rawTranscript = rawTranscript
        self.targetAppName = targetAppName
        self.targetBundleIdentifier = targetBundleIdentifier
        self.actionLabel = actionLabel
        self.outcome = outcome
    }
}

final class DictationHistoryStore: @unchecked Sendable {
    static let shared = DictationHistoryStore()

    private let lock = NSLock()
    private let fileURL: URL
    private let maxEntries: Int
    private var entries: [DictationHistoryEntry]

    init(
        fileURL: URL = DictationHistoryStore.defaultFileURL,
        maxEntries: Int = 50
    ) {
        self.fileURL = fileURL
        self.maxEntries = maxEntries
        self.entries = Self.load(from: fileURL)
    }

    func loadEntries() -> [DictationHistoryEntry] {
        lock.lock()
        let entries = entries
        lock.unlock()
        return entries
    }

    @discardableResult
    func append(_ entry: DictationHistoryEntry) -> [DictationHistoryEntry] {
        lock.lock()
        entries.insert(entry, at: 0)
        if entries.count > maxEntries {
            entries.removeLast(entries.count - maxEntries)
        }
        let snapshot = entries
        lock.unlock()
        save(snapshot)
        return snapshot
    }

    func clear() {
        lock.lock()
        entries = []
        lock.unlock()
        save([])
    }

    private func save(_ entries: [DictationHistoryEntry]) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(entries).write(to: fileURL, options: .atomic)
        } catch {
            // History is a recovery aid; dictation should never fail because persistence did.
        }
    }

    private static func load(from url: URL) -> [DictationHistoryEntry] {
        guard let data = try? Data(contentsOf: url) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([DictationHistoryEntry].self, from: data)) ?? []
    }

    static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("com.mukul.WhisperBubble", isDirectory: true)
            .appendingPathComponent("History", isDirectory: true)
            .appendingPathComponent("dictation-history.json")
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("WhisperBubble-dictation-history.json")
    }
}
