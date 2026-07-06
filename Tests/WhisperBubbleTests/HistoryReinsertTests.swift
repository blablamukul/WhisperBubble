import XCTest
@preconcurrency import ApplicationServices
@testable import WhisperBubble

@MainActor
final class HistoryReinsertTests: XCTestCase {
    func testFailedHistoryReinsertSchedulesFailureDismissal() async {
        let model = WhisperBubbleModel()
        model.historyEnabled = false
        model.insertionService = InsertionService(
            client: FixedInsertionClient(result: .failed("Paste verification failed."))
        )
        let entry = DictationHistoryEntry(
            finalText: "recover me",
            rawTranscript: "recover me",
            targetAppName: nil,
            targetBundleIdentifier: nil,
            actionLabel: "Insert",
            outcome: .failed
        )

        model.reinsertHistoryEntry(entry)

        await eventually {
            if case .failed("Paste verification failed.") = model.mode {
                return model.transcript == "recover me"
            }
            return false
        }
        XCTAssertNotNil(model.closeTimer)
    }

    private func eventually(
        timeoutNanoseconds: UInt64 = 1_000_000_000,
        _ condition: @escaping () -> Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while DispatchTime.now().uptimeNanoseconds < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Condition was not met in time", file: file, line: line)
    }
}

@MainActor
private final class FixedInsertionClient: TextInsertionClient {
    private let result: TextInsertionResult

    init(result: TextInsertionResult) {
        self.result = result
    }

    func insertText(
        _ text: String,
        submit: Bool,
        advanceField: Bool,
        preferredElement: AXUIElement?
    ) async -> TextInsertionResult {
        result
    }
}
