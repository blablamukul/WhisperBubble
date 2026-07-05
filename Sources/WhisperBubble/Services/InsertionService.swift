import Foundation
@preconcurrency import ApplicationServices

@MainActor
protocol TextInsertionClient: AnyObject {
    func insertText(
        _ text: String,
        submit: Bool,
        advanceField: Bool,
        preferredElement: AXUIElement?
    ) async -> TextInsertionResult
}

extension AccessibilityBridge: TextInsertionClient {}

@MainActor
final class InsertionService {
    private let client: TextInsertionClient

    init(client: TextInsertionClient) {
        self.client = client
    }

    func insert(
        _ text: String,
        submit: Bool = false,
        advanceField: Bool = false,
        preferredElement: AXUIElement? = nil
    ) async -> TextInsertionResult {
        await client.insertText(
            text,
            submit: submit,
            advanceField: advanceField,
            preferredElement: preferredElement
        )
    }
}
