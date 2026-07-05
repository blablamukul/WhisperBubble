import XCTest
@testable import WhisperBubble

final class ComputerUseRoutineStoreTests: XCTestCase {
    func testMatcherFindsRunRoutineCommandByName() {
        let routine = Self.routine(name: "Open Standup")

        let match = ComputerUseRoutineMatcher.match(
            transcript: "run open standup bubble",
            commandWord: "bubble",
            routines: [routine]
        )

        XCTAssertEqual(match?.id, routine.id)
    }

    func testMatcherIgnoresPlainDictation() {
        XCTAssertNil(
            ComputerUseRoutineMatcher.requestedName(
                transcript: "run open standup tomorrow",
                commandWord: "bubble"
            )
        )
    }

    func testStoreSavesRenamesMarksRunAndDeletesRoutine() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhisperBubbleRoutineTests-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("routines.json")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }

        let store = ComputerUseRoutineStore(fileURL: fileURL)
        let saved = store.save(
            ComputerUseRoutineDraft(
                suggestedName: "Open Standup",
                goal: "open standup notes",
                appName: "Chrome",
                bundleIdentifier: "com.google.Chrome",
                planTrace: ["Turn 1: Navigate to standup", "Done: Standup ready"],
                successfulTurnCount: 2
            )
        )

        XCTAssertEqual(store.load().first?.name, "Open Standup")
        XCTAssertTrue(saved.promptHint.contains("Successful trace"))

        store.rename(id: saved.id, to: "Daily Standup")
        XCTAssertEqual(store.load().first?.name, "Daily Standup")

        store.markRun(id: saved.id)
        XCTAssertNotNil(store.load().first?.lastRunAt)

        store.delete(id: saved.id)
        XCTAssertTrue(store.load().isEmpty)
    }

    func testUniqueNamesAvoidCollision() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhisperBubbleRoutineTests-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("routines.json")
        defer {
            try? FileManager.default.removeItem(at: directory)
        }

        let store = ComputerUseRoutineStore(fileURL: fileURL)
        _ = store.save(Self.draft(name: "Open Standup"))
        _ = store.save(Self.draft(name: "Open Standup"))

        XCTAssertEqual(store.load().map(\.name), ["Open Standup 2", "Open Standup"])
    }

    private static func draft(name: String) -> ComputerUseRoutineDraft {
        ComputerUseRoutineDraft(
            suggestedName: name,
            goal: "open standup notes",
            appName: nil,
            bundleIdentifier: nil,
            planTrace: [],
            successfulTurnCount: nil
        )
    }

    private static func routine(name: String) -> ComputerUseRoutine {
        ComputerUseRoutine(
            id: UUID(),
            name: name,
            goal: "open standup notes",
            appName: "Chrome",
            bundleIdentifier: "com.google.Chrome",
            planTrace: [],
            successfulTurnCount: nil,
            createdAt: Date(),
            updatedAt: Date(),
            lastRunAt: nil
        )
    }
}
