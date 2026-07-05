import Foundation

struct MetricsSnapshot: Codable, Equatable {
    var counters: [String: Int]
    var histograms: [String: [Double]]
    var updatedAt: Date?

    static let empty = MetricsSnapshot(counters: [:], histograms: [:], updatedAt: nil)

    func counter(_ key: String) -> Int {
        counters[key, default: 0]
    }

    func histogramAverage(_ key: String) -> Double? {
        guard let values = histograms[key], !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    func histogramCount(_ key: String) -> Int {
        histograms[key]?.count ?? 0
    }
}

final class MetricsStore: @unchecked Sendable {
    static let shared = MetricsStore()

    private let lock = NSLock()
    private let fileURL: URL
    private let maxHistogramSamples = 250
    private var snapshot: MetricsSnapshot

    init(fileURL: URL = MetricsStore.defaultFileURL) {
        self.fileURL = fileURL
        self.snapshot = Self.load(from: fileURL)
    }

    func increment(_ key: String, by amount: Int = 1) {
        guard !AdvancedSettingsStore.loadMetricsOptOut() else { return }
        lock.lock()
        snapshot.counters[key, default: 0] += amount
        snapshot.updatedAt = Date()
        let snapshot = snapshot
        lock.unlock()
        save(snapshot)
    }

    func record(_ key: String, value: Double) {
        guard !AdvancedSettingsStore.loadMetricsOptOut(),
              value.isFinite
        else {
            return
        }
        lock.lock()
        var values = snapshot.histograms[key, default: []]
        values.append(value)
        if values.count > maxHistogramSamples {
            values.removeFirst(values.count - maxHistogramSamples)
        }
        snapshot.histograms[key] = values
        snapshot.updatedAt = Date()
        let snapshot = snapshot
        lock.unlock()
        save(snapshot)
    }

    func currentSnapshot() -> MetricsSnapshot {
        lock.lock()
        let snapshot = snapshot
        lock.unlock()
        return snapshot
    }

    private func save(_ snapshot: MetricsSnapshot) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(snapshot).write(to: fileURL, options: .atomic)
        } catch {
            // Metrics are local diagnostics only; app behavior must not depend on them.
        }
    }

    private static func load(from url: URL) -> MetricsSnapshot {
        guard let data = try? Data(contentsOf: url) else {
            return .empty
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(MetricsSnapshot.self, from: data)) ?? .empty
    }

    static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("com.mukul.WhisperBubble", isDirectory: true)
            .appendingPathComponent("Metrics", isDirectory: true)
            .appendingPathComponent("metrics.json")
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("WhisperBubble-metrics.json")
    }
}

enum MetricKey {
    static let realtimeConnectMilliseconds = "realtime.connect_ms"
    static let realtimeConnectFailure = "realtime.connect_failure"
    static let realtimeRetry = "realtime.retry"
    static let fallbackTimerFire = "transcription.fallback_timer_fire"
    static let fallbackTranscriberUse = "transcription.offline_fallback_use"
    static let insertStrategyAccessibility = "insert.strategy.accessibility_value"
    static let insertStrategyPasteboard = "insert.strategy.pasteboard"
    static let insertVerifyPass = "insert.verify_pass"
    static let insertVerifyFail = "insert.verify_fail"
    static let secureInputHit = "insert.secure_input_hit"
    static let hotkeyRegistrationFailure = "hotkey.registration_failure"
    static let computerUseOutcomePrefix = "computer_use.outcome."
    static let computerUseTurns = "computer_use.turns"
    static let computerUseRoutineTurns = "computer_use.routine_turns"
    static let askLatencyMilliseconds = "ask.latency_ms"
    static let askFailure = "ask.failure"
    static let askPartialStreamDrop = "ask.partial_stream_drop"
}
