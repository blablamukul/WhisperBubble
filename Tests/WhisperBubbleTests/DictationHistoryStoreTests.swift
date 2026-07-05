import XCTest
@testable import WhisperBubble

final class DictationHistoryStoreTests: XCTestCase {
    func testAppendPersistsNewestFirstAndCapsEntries() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("history.json")
        let store = DictationHistoryStore(fileURL: fileURL, maxEntries: 2)

        store.append(entry(text: "first"))
        store.append(entry(text: "second"))
        store.append(entry(text: "third"))

        XCTAssertEqual(store.loadEntries().map(\.finalText), ["third", "second"])

        let reloaded = DictationHistoryStore(fileURL: fileURL, maxEntries: 2)
        XCTAssertEqual(reloaded.loadEntries().map(\.finalText), ["third", "second"])
    }

    func testClearRemovesEntries() {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("history.json")
        let store = DictationHistoryStore(fileURL: fileURL, maxEntries: 50)
        store.append(entry(text: "hello"))

        store.clear()

        XCTAssertTrue(store.loadEntries().isEmpty)
    }

    private func entry(text: String) -> DictationHistoryEntry {
        DictationHistoryEntry(
            finalText: text,
            rawTranscript: nil,
            targetAppName: "TextEdit",
            targetBundleIdentifier: "com.apple.TextEdit",
            actionLabel: "Inserted",
            outcome: .inserted
        )
    }
}
