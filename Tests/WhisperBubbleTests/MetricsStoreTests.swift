import Foundation
import XCTest
@testable import WhisperBubble

final class MetricsStoreTests: XCTestCase {
    func testPersistsCountersAndHistograms() throws {
        let originalOptOut = AdvancedSettingsStore.loadMetricsOptOut()
        AdvancedSettingsStore.saveMetricsOptOut(false)
        defer {
            AdvancedSettingsStore.saveMetricsOptOut(originalOptOut)
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhisperBubbleMetricsTests-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("metrics.json")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }

        let store = MetricsStore(fileURL: fileURL)
        store.increment("insert.verify_pass")
        store.increment("insert.verify_pass")
        store.record("realtime.connect_ms", value: 120)
        store.record("realtime.connect_ms", value: 180)

        let reloaded = MetricsStore(fileURL: fileURL).currentSnapshot()
        XCTAssertEqual(reloaded.counter("insert.verify_pass"), 2)
        XCTAssertEqual(reloaded.histogramAverage("realtime.connect_ms"), 150)
        XCTAssertNotNil(reloaded.updatedAt)
    }

    func testMetricsOptOutSuppressesNewSamples() {
        let originalOptOut = AdvancedSettingsStore.loadMetricsOptOut()
        AdvancedSettingsStore.saveMetricsOptOut(true)
        defer {
            AdvancedSettingsStore.saveMetricsOptOut(originalOptOut)
        }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhisperBubbleMetricsTests-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("metrics.json")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }

        let store = MetricsStore(fileURL: fileURL)
        store.increment(MetricKey.insertVerifyPass)
        store.record(MetricKey.askLatencyMilliseconds, value: 240)

        let snapshot = store.currentSnapshot()
        XCTAssertEqual(snapshot.counter(MetricKey.insertVerifyPass), 0)
        XCTAssertEqual(snapshot.histogramCount(MetricKey.askLatencyMilliseconds), 0)
        XCTAssertNil(snapshot.updatedAt)
    }
}
