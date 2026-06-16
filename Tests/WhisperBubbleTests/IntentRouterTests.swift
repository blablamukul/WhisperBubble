import XCTest
@testable import WhisperBubble

final class IntentRouterTests: XCTestCase {
    func testLiteralEnterStaysInsert() async {
        let result = await route(
            transcript: "please type the words press enter in the note"
        )

        XCTAssertEqual(result.command.action, .insert)
        XCTAssertEqual(result.command.text, "please type the words press enter in the note")
        XCTAssertEqual(result.decision.afterInsert, .none)
        XCTAssertEqual(result.decision.kind, .insert)
    }

    func testSelectedTranslateRoutesToSelectionRewrite() async {
        let result = await route(
            transcript: "translate this to Hindi",
            selectedText: "Can we meet tomorrow?"
        )

        XCTAssertEqual(result.decision.kind, .rewriteSelection)
        XCTAssertEqual(result.command.requestedMode, .rewriteSelection)
        XCTAssertTrue(result.command.wantsSelectionRewrite)
    }

    func testTranslateRoutesToSelectionRewriteBeforeClipboardFallbackFindsSelection() async {
        let result = await route(
            transcript: "translate this to Hindi"
        )

        XCTAssertEqual(result.decision.kind, .rewriteSelection)
        XCTAssertEqual(result.command.requestedMode, .rewriteSelection)
        XCTAssertTrue(result.command.wantsSelectionRewrite)
    }

    func testSelectedLiteralTextStillInserts() async {
        let result = await route(
            transcript: "Friday works for me",
            selectedText: "Can we meet Thursday?"
        )

        XCTAssertEqual(result.decision.kind, .insert)
        XCTAssertEqual(result.command.action, .insert)
        XCTAssertEqual(result.command.text, "Friday works for me")
        XCTAssertFalse(result.command.wantsSelectionRewrite)
    }

    func testFillThisFormRoutesWhenFieldsAreVisible() async {
        let result = await route(
            transcript: "fill this form name John Smith email john@example.com",
            visibleFields: [
                field(id: 1, label: "Name"),
                field(id: 2, label: "Email")
            ]
        )

        XCTAssertEqual(result.decision.kind, .fillForm)
        XCTAssertEqual(result.command.action, .fillFormFields)
        XCTAssertEqual(result.decision.risk, .medium)
    }

    func testLabeledPlainTextDoesNotBecomeFormWithoutFields() async {
        let result = await route(
            transcript: "my name is John Smith and my email is john@example.com"
        )

        XCTAssertEqual(result.decision.kind, .insert)
        XCTAssertEqual(result.command.action, .insert)
    }

    func testClickSubmitRequiresApproval() async {
        let result = await route(
            transcript: "click submit bubble",
            visibleControls: [
                control(id: 1, label: "Submit")
            ]
        )

        XCTAssertEqual(result.decision.kind, .computerUse)
        XCTAssertEqual(result.command.action, .controlApp)
        XCTAssertEqual(result.decision.risk, .high)
        XCTAssertTrue(result.decision.requiresConfirmation)
    }

    func testAgentBookingRequiresApproval() async {
        let result = await route(
            transcript: "book a flight to Delhi next Friday agent bubble",
            visibleControls: [
                control(id: 1, label: "Search")
            ]
        )

        XCTAssertEqual(result.decision.kind, .computerUse)
        XCTAssertEqual(result.command.action, .controlApp)
        XCTAssertEqual(result.decision.risk, .high)
        XCTAssertTrue(result.decision.requiresConfirmation)
    }

    private func route(
        transcript: String,
        selectedText: String? = nil,
        visibleFields: [FormFieldCandidateDescriptor] = [],
        visibleControls: [ComputerUseControlDescriptor] = []
    ) async -> IntentRoutingResult {
        await IntentRouter.route(
            IntentRouteRequest(
                transcript: transcript,
                commandWord: "bubble",
                selectedText: selectedText,
                lastInsertText: nil,
                focusedRole: "AXTextArea",
                visibleFields: visibleFields,
                visibleControls: visibleControls,
                appName: "Notes",
                bundleIdentifier: "com.apple.Notes"
            ),
            commandsEnabled: true,
            llmService: nil
        )
    }

    private func field(id: Int, label: String) -> FormFieldCandidateDescriptor {
        FormFieldCandidateDescriptor(
            id: id,
            label: label,
            role: "AXTextField",
            valuePreview: nil,
            frameDescription: nil,
            nearbyText: [label],
            isSettable: true
        )
    }

    private func control(id: Int, label: String) -> ComputerUseControlDescriptor {
        ComputerUseControlDescriptor(
            id: id,
            label: label,
            role: "AXButton",
            valuePreview: nil,
            frameDescription: nil,
            nearbyText: [label],
            isSettable: false,
            actions: ["AXPress"]
        )
    }
}
