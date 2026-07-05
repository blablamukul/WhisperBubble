import Foundation
import XCTest
@testable import WhisperBubble

final class LLMRetryPolicyTests: XCTestCase {
    func testIdempotentOperationsRetryOnce() {
        XCTAssertEqual(LLMRetryPolicy.maxAttempts(operation: "rewrite"), 2)
        XCTAssertEqual(LLMRetryPolicy.maxAttempts(operation: "intent_route"), 2)
        XCTAssertEqual(LLMRetryPolicy.maxAttempts(operation: "form_fill"), 2)
    }

    func testComputerUseAgentTurnsDoNotRetry() {
        XCTAssertEqual(LLMRetryPolicy.maxAttempts(operation: "computer_use_agent"), 1)
    }

    func testRetryableHTTPStatuses() {
        XCTAssertTrue(LLMRetryPolicy.shouldRetryStatus(429))
        XCTAssertTrue(LLMRetryPolicy.shouldRetryStatus(500))
        XCTAssertTrue(LLMRetryPolicy.shouldRetryStatus(503))
        XCTAssertFalse(LLMRetryPolicy.shouldRetryStatus(400))
        XCTAssertFalse(LLMRetryPolicy.shouldRetryStatus(404))
    }

    func testRetryableTransportErrors() {
        XCTAssertTrue(LLMRetryPolicy.shouldRetryURLErrorCode(NSURLErrorTimedOut))
        XCTAssertTrue(LLMRetryPolicy.shouldRetryURLErrorCode(NSURLErrorNetworkConnectionLost))
        XCTAssertFalse(LLMRetryPolicy.shouldRetryURLErrorCode(NSURLErrorUserCancelledAuthentication))
    }
}
