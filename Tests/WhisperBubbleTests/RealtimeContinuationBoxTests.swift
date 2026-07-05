import XCTest
@testable import WhisperBubble

final class RealtimeContinuationBoxTests: XCTestCase {
    func testSecondResumeIsIgnored() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let box = RealtimeContinuationBox(continuation)

            box.resume()
            box.resume(throwing: TestError.secondResume)
        }
    }

    func testConcurrentResumesCompleteOnlyOnce() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let box = RealtimeContinuationBox(continuation)

            DispatchQueue.concurrentPerform(iterations: 8) { index in
                if index.isMultiple(of: 2) {
                    box.resume()
                } else {
                    box.resume(throwing: TestError.secondResume)
                }
            }
        }
    }
}

private enum TestError: Error {
    case secondResume
}
