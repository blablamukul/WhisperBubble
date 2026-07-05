import XCTest
@preconcurrency import ApplicationServices
@testable import WhisperBubble

@MainActor
final class InsertionServiceTests: XCTestCase {
    func testForwardsInsertOptionsToClient() async {
        let client = FakeTextInsertionClient(
            result: .inserted(strategy: .accessibilityValue, verified: true)
        )
        let service = InsertionService(client: client)

        let result = await service.insert("hello", submit: true, advanceField: false)

        XCTAssertTrue(result.inserted)
        XCTAssertEqual(client.requests, [
            FakeTextInsertionClient.Request(
                text: "hello",
                submit: true,
                advanceField: false,
                preferredElementProvided: false
            )
        ])
    }

    func testReturnsCopiedInsteadResult() async {
        let client = FakeTextInsertionClient(
            result: .copiedInstead("Secure field - copied instead")
        )
        let service = InsertionService(client: client)

        let result = await service.insert("secret")

        XCTAssertTrue(result.copiedInstead)
        XCTAssertEqual(result.message, "Secure field - copied instead")
    }
}

@MainActor
private final class FakeTextInsertionClient: TextInsertionClient {
    struct Request: Equatable {
        let text: String
        let submit: Bool
        let advanceField: Bool
        let preferredElementProvided: Bool
    }

    private let result: TextInsertionResult
    private(set) var requests: [Request] = []

    init(result: TextInsertionResult) {
        self.result = result
    }

    func insertText(
        _ text: String,
        submit: Bool,
        advanceField: Bool,
        preferredElement: AXUIElement?
    ) async -> TextInsertionResult {
        requests.append(
            Request(
                text: text,
                submit: submit,
                advanceField: advanceField,
                preferredElementProvided: preferredElement != nil
            )
        )
        return result
    }
}
