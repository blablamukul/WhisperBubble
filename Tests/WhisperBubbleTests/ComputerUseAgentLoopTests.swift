import XCTest
@testable import WhisperBubble

@MainActor
final class ComputerUseAgentLoopTests: XCTestCase {
    func testLoopStopsOnDone() async {
        let observer = FakeComputerUseObserver(observations: [Self.observation()])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(
                kind: .done,
                actions: [],
                summary: "Finished",
                question: "",
                reason: ""
            )
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(input: Self.input()) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(result.summary, "Finished")
        XCTAssertEqual(observer.captureCount, 1)
        XCTAssertTrue(executor.executedActions.isEmpty)
    }

    func testLoopExecutesActionsThenReobserves() async {
        let observer = FakeComputerUseObserver(observations: [
            Self.observation(focusedElementID: 1),
            Self.observation(focusedElementID: 2)
        ])
        let action = ComputerUseAgentAction(action: "click", elementID: 1, label: "Menu")
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .actions, actions: [action], summary: "", question: "", reason: "Open menu"),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Done", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(input: Self.input()) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(observer.captureCount, 2)
        XCTAssertEqual(provider.requests.count, 2)
        XCTAssertEqual(provider.requests.last?.previousActionResult?.completedActions, 1)
        XCTAssertEqual(executor.executedActions, [[action]])
    }

    func testRoutinePriorIsPassedToProviderWhileLoopStillObserves() async {
        let observer = FakeComputerUseObserver(observations: [Self.observation()])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Replayed", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(
            input: Self.input(routinePrior: "Successful trace:\nTurn 1: open standup")
        ) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(observer.captureCount, 1)
        XCTAssertEqual(provider.requests.first?.routinePrior, "Successful trace:\nTurn 1: open standup")
    }

    func testMaxTurnGuardStopsLoopAtHardCapDespiteProgress() async {
        let observer = FakeComputerUseObserver(observations: [Self.observation()])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(
                kind: .actions,
                actions: [ComputerUseAgentAction(action: "click", elementID: 1, label: "Next")],
                summary: "",
                question: "",
                reason: ""
            ),
            ComputerUseAgentDecision(
                kind: .actions,
                actions: [ComputerUseAgentAction(action: "click", elementID: 2, label: "Continue")],
                summary: "",
                question: "",
                reason: ""
            )
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(
            provider: provider,
            observer: observer,
            executor: executor,
            configuration: ComputerUseLoopConfiguration(maxTurns: 1, maxActionCount: 10, timeoutSeconds: 30)
        )

        let result = await loop.start(input: Self.input()) { _ in }

        // Progressing turns extend the soft budget (1) up to the hard cap (2).
        XCTAssertEqual(result.outcome, .maxTurnsReached)
        XCTAssertEqual(observer.captureCount, 2)
        XCTAssertEqual(executor.executedActions.count, 2)
    }

    func testMaxTurnGuardWithoutDynamicExtensionStopsAtConfiguredTurns() async {
        let observer = FakeComputerUseObserver(observations: [Self.observation()])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(
                kind: .actions,
                actions: [ComputerUseAgentAction(action: "click", elementID: 1, label: "Next")],
                summary: "",
                question: "",
                reason: ""
            )
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(
            provider: provider,
            observer: observer,
            executor: executor,
            configuration: ComputerUseLoopConfiguration(
                maxTurns: 1,
                maxActionCount: 10,
                timeoutSeconds: 30,
                allowsDynamicTurnExtension: false
            )
        )

        let result = await loop.start(input: Self.input()) { _ in }

        XCTAssertEqual(result.outcome, .maxTurnsReached)
        XCTAssertEqual(observer.captureCount, 1)
        XCTAssertEqual(executor.executedActions.count, 1)
    }

    func testProviderRetryRecoversWithDegradedObservation() async {
        let pageContent = ComputerUseWebPageContent(
            title: "Fixture",
            text: "Readable page content",
            blockCount: 1,
            characterCount: 21,
            isTruncated: false,
            source: "dom"
        )
        let webSemantics = ComputerUseWebSemanticObservation(
            status: .connected,
            page: Self.webPage(url: "https://example.com"),
            activeElementID: nil,
            nodes: [Self.webButton(id: 10, accessibleName: "Search")],
            visibleText: ["Search"],
            pageContent: pageContent
        )
        let observer = FakeComputerUseObserver(observations: [
            Self.observation(webSemantics: webSemantics)
        ])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Recovered", question: "", reason: "")
        ])
        provider.pendingErrors = [
            LLMServiceError.invalidResponse("The request timed out."),
            LLMServiceError.invalidResponse("The request timed out.")
        ]
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(input: Self.input()) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(result.summary, "Recovered")
        XCTAssertEqual(provider.requests.count, 3)
        XCTAssertNotNil(provider.requests[0].observation.webSemantics?.pageContent)
        XCTAssertNil(provider.requests[1].observation.webSemantics?.pageContent)
        XCTAssertNil(provider.requests[2].observation.webSemantics?.pageContent)
    }

    func testRepeatedIdenticalActionTurnsStopTheLoop() async {
        let repeatedDecision = ComputerUseAgentDecision(
            kind: .actions,
            actions: [ComputerUseAgentAction(action: "click", elementID: 1, label: "Next")],
            summary: "",
            question: "",
            reason: ""
        )
        let observer = FakeComputerUseObserver(observations: [Self.observation()])
        let provider = FakeComputerUseProvider(decisions: [
            repeatedDecision,
            repeatedDecision,
            repeatedDecision,
            repeatedDecision
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(input: Self.input()) { _ in }

        XCTAssertEqual(result.outcome, .failed)
        XCTAssertTrue(result.summary.lowercased().contains("repeated"))
        XCTAssertEqual(executor.executedActions.count, 2)
    }

    func testCoordinateActionsAreScaledFromScreenshotSpace() async {
        let screenshot = ComputerUseScreenshot(
            path: nil,
            mimeType: "image/jpeg",
            base64Data: nil,
            width: 864,
            height: 540,
            coordinateScale: 0.5
        )
        let observer = FakeComputerUseObserver(observations: [
            Self.observation(screenshot: screenshot)
        ])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(
                kind: .actions,
                actions: [
                    ComputerUseAgentAction(action: "click", elementID: 0, label: "Result row", x: 200, y: 100)
                ],
                summary: "",
                question: "",
                reason: ""
            ),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Clicked", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(input: Self.input()) { _ in }

        XCTAssertEqual(result.outcome, .done)
        let executed = executor.executedActions.first?.first
        XCTAssertEqual(executed?.x, 400)
        XCTAssertEqual(executed?.y, 200)
    }

    func testDoneAnswerRunsFinalizationAndUsesDisplaySpec() async throws {
        let spec = try XCTUnwrap(ResultDisplaySpec.fromJSON([
            "version": 2,
            "surface": "result_card",
            "title": "Cheapest flight",
            "blocks": [
                ["type": "text", "text": "IndiGo 6E-104, ₹4,321"]
            ]
        ]))
        let observer = FakeComputerUseObserver(observations: [Self.observation()])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(
                kind: .done,
                actions: [],
                summary: "Cheapest flight is IndiGo 6E-104 at ₹4,321",
                question: "",
                reason: "",
                resultKind: .answer,
                resultTitle: "Cheapest flight",
                resultItems: [ResultItem(label: "IndiGo 6E-104", value: "₹4,321")]
            )
        ])
        provider.finalizationResult = spec
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(input: Self.input("find the cheapest flight computer bubble")) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(provider.finalizationRequests.count, 1)
        XCTAssertEqual(provider.finalizationRequests.first?.resultKind, .answer)
        XCTAssertEqual(result.resultPresentation?.displaySpec, spec)
    }

    func testChromeDOMBatchSplitsAtMutationBoundary() async {
        let webSemantics = ComputerUseWebSemanticObservation(
            status: .connected,
            page: Self.webPage(url: "https://www.google.com/travel/flights"),
            activeElementID: nil,
            nodes: [
                Self.webButton(id: 680, accessibleName: "Trip type"),
                Self.webNode(id: 679, accessibleName: "Where to?")
            ],
            visibleText: ["Trip type", "Where to?"]
        )
        let observer = FakeComputerUseObserver(observations: [
            Self.observation(webSemantics: webSemantics)
        ])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(
                kind: .actions,
                actions: [
                    ComputerUseAgentAction(action: "click", elementID: 680, label: "Trip type"),
                    ComputerUseAgentAction(action: "type", elementID: 679, label: "Destination", text: "Delhi")
                ],
                summary: "",
                question: "",
                reason: ""
            ),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Set", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(input: Self.chromeInput("set one way to Delhi computer bubble")) { _ in }

        // The DOM-mutating click must not drag the typed action into the same
        // execution pass; the loop re-observes so ids can be re-resolved.
        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(executor.executedActions.count, 1)
        XCTAssertEqual(executor.executedActions.first?.map(\.action), ["click"])
    }

    func testResponseChainReanchorsEverySixTurns() async {
        let observer = FakeComputerUseObserver(observations: [Self.observation()])
        var decisions: [ComputerUseAgentDecision] = []
        for turn in 0..<8 {
            decisions.append(ComputerUseAgentDecision(
                kind: .actions,
                actions: [ComputerUseAgentAction(action: "click", elementID: turn + 1, label: "Step \(turn + 1)")],
                summary: "",
                question: "",
                reason: ""
            ))
        }
        decisions.append(ComputerUseAgentDecision(kind: .done, actions: [], summary: "Done", question: "", reason: ""))
        let provider = FakeComputerUseProvider(decisions: decisions)
        provider.autoResponseIDs = true
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(input: Self.input()) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(provider.requests.count, 9)
        XCTAssertNil(provider.requests[0].previousResponseID)
        XCTAssertEqual(provider.requests[1].previousResponseID, "resp-0")
        XCTAssertEqual(provider.requests[5].previousResponseID, "resp-4")
        // Turn 6 re-anchors so the server-side chain cannot grow unboundedly.
        XCTAssertNil(provider.requests[6].previousResponseID)
        XCTAssertEqual(provider.requests[7].previousResponseID, "resp-6")
    }

    func testTurnHistoryIsPassedToProvider() async {
        let observer = FakeComputerUseObserver(observations: [Self.observation()])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(
                kind: .actions,
                actions: [ComputerUseAgentAction(action: "click", elementID: 1, label: "Next")],
                summary: "",
                question: "",
                reason: "Open the menu"
            ),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Done", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(input: Self.input()) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(provider.requests.count, 2)
        XCTAssertTrue(provider.requests[0].turnHistory.isEmpty)
        let historyLine = provider.requests[1].turnHistory.first ?? ""
        XCTAssertTrue(historyLine.contains("Turn 1"))
        XCTAssertTrue(historyLine.contains("Open the menu"))
        XCTAssertTrue(historyLine.contains("Click"))
    }

    func testHighRiskActionPausesForApprovalAndCanResume() async throws {
        let observer = FakeComputerUseObserver(observations: [
            Self.observation(),
            Self.observation(focusedElementID: 2)
        ])
        let riskyAction = ComputerUseAgentAction(action: "click", elementID: 9, label: "Confirm booking")
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .actions, actions: [riskyAction], summary: "", question: "", reason: "Confirm"),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Booked", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let paused = await loop.start(input: Self.input("book a flight to Delhi next Friday agent bubble")) { _ in }

        XCTAssertEqual(paused.outcome, .approvalRequired)
        XCTAssertEqual(paused.approval?.risk, .high)
        XCTAssertTrue(executor.executedActions.isEmpty)

        let approval = try XCTUnwrap(paused.approval)
        let resumed = await loop.resumeAfterApproval(approval) { _ in }

        XCTAssertEqual(resumed.outcome, .done)
        XCTAssertEqual(resumed.summary, "Booked")
        XCTAssertEqual(executor.executedActions, [[riskyAction]])
        XCTAssertEqual(observer.captureCount, 2)
    }

    func testFullAccessExecutesHighRiskActionWithoutApprovalPause() async {
        let observer = FakeComputerUseObserver(observations: [
            Self.observation(),
            Self.observation(focusedElementID: 2)
        ])
        let riskyAction = ComputerUseAgentAction(action: "click", elementID: 9, label: "Confirm booking")
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .actions, actions: [riskyAction], summary: "", question: "", reason: "Confirm"),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Booked", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(
            provider: provider,
            observer: observer,
            executor: executor,
            configuration: ComputerUseLoopConfiguration(allowsHighRiskActionsWithoutApproval: true)
        )

        let result = await loop.start(input: Self.input("book a flight to Delhi next Friday agent bubble")) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(result.summary, "Booked")
        XCTAssertEqual(executor.executedActions, [[riskyAction]])
        XCTAssertEqual(observer.captureCount, 2)
    }

    func testResolvedSubmitButtonIsHighRisk() {
        let action = ComputerUseAgentAction(action: "click", elementID: 42, label: "")
        let observation = Self.observationWithControl(id: 42, label: "Submit")

        let risk = ComputerUseRiskPolicy.risk(
            for: [action],
            decisionText: "Continue",
            observation: observation
        )

        XCTAssertEqual(risk, .high)
    }

    func testResolvedFilterCancelChipIsNotHighRisk() {
        let action = ComputerUseAgentAction(action: "click", elementID: 43, label: "")
        let observation = Self.observationWithControl(id: 43, label: "Cancel filter")

        let risk = ComputerUseRiskPolicy.risk(
            for: [action],
            decisionText: "cancel the filter",
            observation: observation
        )

        XCTAssertEqual(risk, .medium)
    }

    func testFullAccessStillPausesForFinalMailSend() async throws {
        let gmailObservation = Self.observation(
            webSemantics: ComputerUseWebSemanticObservation(
                status: .connected,
                page: Self.webPage(url: "https://mail.google.com/mail/u/0/#inbox"),
                activeElementID: nil,
                nodes: [],
                visibleText: ["New Message", "To", "Subject", "Send"]
            )
        )
        let observer = FakeComputerUseObserver(observations: [
            gmailObservation,
            Self.observation(focusedElementID: 2)
        ])
        let sendAction = ComputerUseAgentAction(action: "click", elementID: 9, label: "Send")
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .actions, actions: [sendAction], summary: "", question: "", reason: "Send email"),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Sent", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(
            provider: provider,
            observer: observer,
            executor: executor,
            configuration: ComputerUseLoopConfiguration(allowsHighRiskActionsWithoutApproval: true)
        )

        let paused = await loop.start(input: Self.input("send this email agent bubble")) { _ in }

        XCTAssertEqual(paused.outcome, .approvalRequired)
        XCTAssertEqual(paused.approval?.risk, .high)
        XCTAssertTrue(executor.executedActions.isEmpty)

        let approval = try XCTUnwrap(paused.approval)
        let resumed = await loop.resumeAfterApproval(approval) { _ in }

        XCTAssertEqual(resumed.outcome, .done)
        XCTAssertEqual(resumed.summary, "Sent")
        XCTAssertEqual(executor.executedActions, [[sendAction]])
    }

    func testFullAccessDoesNotPauseForBenignGeminiPromptSubmission() async {
        let setPrompt = ComputerUseAgentAction(
            action: "set_value",
            elementID: 1056,
            label: "Ask Gemini",
            text: "write a poem on cow"
        )
        let submitPrompt = ComputerUseAgentAction(
            action: "press_key",
            elementID: 1056,
            label: "Ask Gemini",
            key: "return"
        )
        let observer = FakeComputerUseObserver(observations: [
            Self.geminiObservation(promptExecutable: false),
            Self.geminiObservation(promptExecutable: true)
        ])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(
                kind: .actions,
                actions: [setPrompt, submitPrompt],
                summary: "",
                question: "",
                reason: "Enter the requested prompt and submit it."
            ),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Submitted", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(
            provider: provider,
            observer: observer,
            executor: executor,
            configuration: ComputerUseLoopConfiguration(allowsHighRiskActionsWithoutApproval: true)
        )

        let result = await loop.start(input: Self.geminiInput("ask Gemini to write a poem on cow agent bubble")) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(result.summary, "Submitted")
        XCTAssertEqual(executor.executedActions, [[setPrompt, submitPrompt]])
        XCTAssertEqual(observer.captureCount, 2)
    }

    func testFullAccessDoesNotPauseForGoogleFlightsFieldSubmission() async {
        let setDestination = ComputerUseAgentAction(
            action: "set_value",
            elementID: 254,
            label: "Where to?",
            text: "Delhi"
        )
        let submitDestination = ComputerUseAgentAction(
            action: "press_key",
            elementID: 254,
            label: "Where to? submit",
            key: "return"
        )
        let observer = FakeComputerUseObserver(observations: [
            Self.googleFlightsObservation(),
            Self.googleFlightsObservation()
        ])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(
                kind: .actions,
                actions: [setDestination, submitDestination],
                summary: "",
                question: "",
                reason: "Enter Delhi in the destination field and submit the field."
            ),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Destination set", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(
            provider: provider,
            observer: observer,
            executor: executor,
            configuration: ComputerUseLoopConfiguration(allowsHighRiskActionsWithoutApproval: true)
        )

        let result = await loop.start(input: Self.chromeInput("find flights from Pune to Delhi computer bubble")) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(executor.executedActions, [[setDestination, submitDestination]])
    }

    func testEmptySelectActionIsDroppedBeforeTypingIntoFlightsField() async {
        let emptyTripTypeSelect = ComputerUseAgentAction(
            action: "select",
            elementID: 255,
            label: "Round trip"
        )
        let setDestination = ComputerUseAgentAction(
            action: "set_value",
            elementID: 254,
            label: "Where to?",
            text: "Delhi"
        )
        let submitDestination = ComputerUseAgentAction(
            action: "press_key",
            elementID: 254,
            label: "Where to? submit",
            key: "return"
        )
        let observer = FakeComputerUseObserver(observations: [
            Self.googleFlightsObservation(),
            Self.googleFlightsObservation()
        ])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(
                kind: .actions,
                actions: [emptyTripTypeSelect, setDestination, submitDestination],
                summary: "",
                question: "",
                reason: "Set up the Google Flights destination field."
            ),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Destination set", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(
            provider: provider,
            observer: observer,
            executor: executor,
            configuration: ComputerUseLoopConfiguration(allowsHighRiskActionsWithoutApproval: true)
        )

        let result = await loop.start(input: Self.chromeInput("find flights from Pune to Delhi computer bubble")) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(executor.executedActions, [[setDestination, submitDestination]])
    }

    func testNativeActionBatchReobservesAfterMutatingClickBeforeTyping() async {
        let newChat = ComputerUseAgentAction(action: "click", elementID: 13, label: "New chat")
        let setPrompt = ComputerUseAgentAction(
            action: "set_value",
            elementID: 1056,
            label: "Ask Gemini",
            text: "write a poem on cow"
        )
        let submitPrompt = ComputerUseAgentAction(
            action: "press_key",
            elementID: 1056,
            label: "Ask Gemini",
            key: "return"
        )
        let observer = FakeComputerUseObserver(observations: [
            Self.geminiObservation(promptExecutable: false),
            Self.geminiObservation(promptExecutable: true),
            Self.geminiObservation(promptExecutable: true)
        ])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(
                kind: .actions,
                actions: [newChat, setPrompt, submitPrompt],
                summary: "",
                question: "",
                reason: "Start a fresh Gemini chat, enter the requested prompt, and submit it."
            ),
            ComputerUseAgentDecision(
                kind: .actions,
                actions: [setPrompt, submitPrompt],
                summary: "",
                question: "",
                reason: "Enter the requested prompt and submit it."
            ),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Submitted", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(
            provider: provider,
            observer: observer,
            executor: executor,
            configuration: ComputerUseLoopConfiguration(allowsHighRiskActionsWithoutApproval: true)
        )
        var events: [ComputerUseLoopEvent] = []

        let result = await loop.start(input: Self.geminiInput("ask Gemini to write a poem on cow agent bubble")) { event in
            events.append(event)
        }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(result.summary, "Submitted")
        XCTAssertEqual(executor.executedActions, [[newChat], [setPrompt, submitPrompt]])
        XCTAssertEqual(observer.captureCount, 3)
        XCTAssertTrue(events.contains(.stabilizing(turn: 0, adapter: nil)))
    }

    func testFullAccessStillPausesForIrreversibleSideEffects() async {
        let observer = FakeComputerUseObserver(observations: [
            Self.observation()
        ])
        let purchaseAction = ComputerUseAgentAction(action: "click", elementID: 9, label: "Purchase")
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .actions, actions: [purchaseAction], summary: "", question: "", reason: "Purchase")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(
            provider: provider,
            observer: observer,
            executor: executor,
            configuration: ComputerUseLoopConfiguration(allowsHighRiskActionsWithoutApproval: true)
        )

        let paused = await loop.start(input: Self.input("buy this agent bubble")) { _ in }

        XCTAssertEqual(paused.outcome, .approvalRequired)
        XCTAssertEqual(paused.approval?.risk, .high)
        XCTAssertTrue(executor.executedActions.isEmpty)
    }

    func testBrowserHostApprovalPausesAndCanResume() async throws {
        let hostApprovalObservation = Self.observation(
            webSemantics: ComputerUseWebSemanticObservation(
                status: .hostApprovalRequired,
                page: Self.webPage(url: "https://mail.google.com/mail/u/0/#inbox"),
                activeElementID: nil,
                nodes: [],
                visibleText: ["Inbox"]
            )
        )
        let allowedObservation = Self.observation(
            webSemantics: ComputerUseWebSemanticObservation(
                status: .connected,
                page: Self.webPage(url: "https://mail.google.com/mail/u/0/#inbox"),
                activeElementID: nil,
                nodes: [
                    ComputerUseWebSemanticNode(
                        id: 7,
                        stableKey: "button:Compose",
                        role: "button",
                        tag: "button",
                        type: "",
                        accessibleName: "Compose",
                        label: "",
                        placeholder: "",
                        title: "",
                        alt: "",
                        textPreview: "Compose",
                        valuePreview: "",
                        rect: nil,
                        cssVisibility: "visible",
                        cssDisplay: "block",
                        cssPointerEvents: "auto",
                        isFocused: false,
                        isChecked: false,
                        isSelected: false,
                        isDisabled: false,
                        isReadOnly: false,
                        isRequired: false,
                        domPath: "body button",
                        iframePath: "",
                        shadowPath: "",
                        nearbyText: [],
                        formContext: [],
                        actions: [.click]
                    )
                ],
                visibleText: ["Compose"]
            )
        )
        let observer = FakeComputerUseObserver(observations: [
            hostApprovalObservation,
            allowedObservation
        ])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Ready", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let paused = await loop.start(input: Self.input("open Gmail agent bubble")) { _ in }

        XCTAssertEqual(paused.outcome, .browserHostApprovalRequired)
        XCTAssertEqual(paused.browserHostApproval?.host, "mail.google.com")
        XCTAssertTrue(provider.requests.isEmpty)

        let approval = try XCTUnwrap(paused.browserHostApproval)
        let resumed = await loop.resumeAfterBrowserHostApproval(approval) { _ in }

        XCTAssertEqual(resumed.outcome, .done)
        XCTAssertEqual(resumed.summary, "Ready")
        XCTAssertEqual(provider.requests.count, 1)
        XCTAssertEqual(provider.requests.first?.observation.webSemantics?.status, .connected)
    }

    func testLoopEventsExposeChromeAdapterWhenDOMBackendIsActionable() async {
        let webSemantics = ComputerUseWebSemanticObservation(
            status: .connected,
            page: Self.webPage(url: "https://example.test/search"),
            activeElementID: nil,
            nodes: [
                Self.webNode(id: 42, accessibleName: "Search")
            ],
            visibleText: ["Search"]
        )
        let observer = FakeComputerUseObserver(observations: [
            Self.observation(webSemantics: webSemantics),
            Self.observation()
        ])
        let action = ComputerUseAgentAction(action: "focus", elementID: 42, label: "Search")
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .actions, actions: [action], summary: "", question: "", reason: "Focus search"),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Ready", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)
        var events: [ComputerUseLoopEvent] = []

        let result = await loop.start(input: Self.input("focus search in Chrome agent bubble")) { event in
            events.append(event)
        }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertTrue(events.contains(.planning(turn: 0, adapter: .chromeExtension)))
        XCTAssertTrue(events.contains(.acting(turn: 0, actions: [action], adapter: .chromeExtension)))
    }

    func testLoopEventsExposeChromeAdapterWhenConnectedDOMHasNoActionableNodes() async {
        let webSemantics = ComputerUseWebSemanticObservation(
            status: .connected,
            page: Self.webPage(url: "about:blank"),
            activeElementID: nil,
            nodes: [],
            visibleText: []
        )
        let observer = FakeComputerUseObserver(observations: [
            Self.observation(webSemantics: webSemantics),
            Self.observation(webSemantics: webSemantics)
        ])
        let action = ComputerUseAgentAction(action: "navigate", text: "https://mail.google.com")
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .actions, actions: [action], summary: "", question: "", reason: "Open Gmail"),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Ready", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)
        var events: [ComputerUseLoopEvent] = []

        let result = await loop.start(input: Self.chromeInput("open Gmail agent bubble")) { event in
            events.append(event)
        }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertTrue(events.contains(.planning(turn: 0, adapter: .chromeExtension)))
        XCTAssertTrue(events.contains(.acting(turn: 0, actions: [action], adapter: .chromeExtension)))
    }

    func testChromeStaleDOMTargetFailureReobservesOnceAfterMutatingAction() async {
        let taskAction = ComputerUseAgentAction(action: "click", elementID: 241, label: "Task")
        let menuSemantics = ComputerUseWebSemanticObservation(
            status: .connected,
            page: Self.webPage(url: "https://dev.azure.com/example/_workitems"),
            activeElementID: nil,
            nodes: [Self.webButton(id: 241, accessibleName: "Task")],
            visibleText: ["New Work Item", "Epic", "Issue", "Task"]
        )
        let formSemantics = ComputerUseWebSemanticObservation(
            status: .connected,
            page: Self.webPage(url: "https://dev.azure.com/example/_workitems"),
            activeElementID: 330,
            nodes: [Self.webNode(id: 330, accessibleName: "Title")],
            visibleText: ["New Task", "Title", "Assigned To"]
        )
        let observer = FakeComputerUseObserver(observations: [
            Self.observation(webSemantics: menuSemantics),
            Self.observation(webSemantics: menuSemantics),
            Self.observation(webSemantics: formSemantics)
        ])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .actions, actions: [taskAction], summary: "", question: "", reason: "Open Task form"),
            ComputerUseAgentDecision(kind: .actions, actions: [taskAction], summary: "", question: "", reason: "Retry stale menu item"),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Task form ready", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor(batches: [
            ComputerUseActionExecutionBatch(results: [
                ComputerUseActionExecutionResult(action: taskAction, succeeded: true, message: "OK")
            ]),
            ComputerUseActionExecutionBatch(results: [
                ComputerUseActionExecutionResult(
                    action: taskAction,
                    succeeded: false,
                    message: "Chrome DOM failed: DOM target not found; AX fallback blocked for Chrome adapter workflow."
                )
            ])
        ])
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)
        var events: [ComputerUseLoopEvent] = []

        let result = await loop.start(input: Self.chromeInput("create a new work item named Test Work Item agent bubble")) { event in
            events.append(event)
        }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(result.summary, "Task form ready")
        XCTAssertEqual(observer.captureCount, 3)
        XCTAssertEqual(provider.requests.count, 3)
        XCTAssertEqual(executor.executedActions, [[taskAction], [taskAction]])
        XCTAssertTrue(events.contains(.stabilizing(turn: 1, adapter: .chromeExtension)))
        XCTAssertEqual(provider.requests.last?.previousActionResult?.failedAction, taskAction)
    }

    func testChromeUnknownStaleElementIDFailureReobservesInsteadOfFailingRun() async {
        // Reproduces the Azure DevOps run where the page re-rendered after
        // Save, the registry issued fresh ids, and the provider clicked a
        // Save id remembered from the previous turn. The unknown-id failure
        // must trigger a re-observe, not end the run.
        let fillAction = ComputerUseAgentAction(action: "set_value", elementID: 1836, label: "Assigned To", text: "SAMAY")
        let staleSaveAction = ComputerUseAgentAction(action: "click", elementID: 1586, label: "Save")
        let freshSaveAction = ComputerUseAgentAction(action: "click", elementID: 1990, label: "Save")
        let formSemantics = ComputerUseWebSemanticObservation(
            status: .connected,
            page: Self.webPage(url: "https://dev.azure.com/example/_workitems"),
            activeElementID: 1836,
            nodes: [
                Self.webNode(id: 1836, accessibleName: "Assigned To"),
                Self.webButton(id: 1990, accessibleName: "Save")
            ],
            visibleText: ["a test story", "Assigned To", "Save"]
        )
        let observer = FakeComputerUseObserver(observations: [
            Self.observation(webSemantics: formSemantics)
        ])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .actions, actions: [fillAction], summary: "", question: "", reason: "Set assignee"),
            ComputerUseAgentDecision(kind: .actions, actions: [staleSaveAction], summary: "", question: "", reason: "Save the story"),
            ComputerUseAgentDecision(kind: .actions, actions: [freshSaveAction], summary: "", question: "", reason: "Save with current id"),
            ComputerUseAgentDecision(kind: .done, actions: [], summary: "Story saved", question: "", reason: "")
        ])
        let executor = FakeComputerUseExecutor(batches: [
            ComputerUseActionExecutionBatch(results: [
                ComputerUseActionExecutionResult(action: fillAction, succeeded: true, message: "OK")
            ]),
            ComputerUseActionExecutionBatch(results: [
                ComputerUseActionExecutionResult(
                    action: staleSaveAction,
                    succeeded: false,
                    message: "Chrome DOM target not found for element 1586; AX fallback blocked for Chrome adapter workflow."
                )
            ]),
            ComputerUseActionExecutionBatch(results: [
                ComputerUseActionExecutionResult(action: freshSaveAction, succeeded: true, message: "OK")
            ])
        ])
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(
            input: Self.chromeInput("create a user story named a test story agent bubble")
        ) { _ in }

        XCTAssertEqual(result.outcome, .done)
        XCTAssertEqual(result.summary, "Story saved")
        XCTAssertEqual(executor.executedActions, [[fillAction], [staleSaveAction], [freshSaveAction]])
    }

    func testLoopBlocksWhisperBubbleSelfControlBeforeProviderRequest() async {
        let observer = FakeComputerUseObserver(observations: [Self.whisperBubbleObservation()])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .actions, actions: [
                ComputerUseAgentAction(action: "click", elementID: 7, label: "Stop")
            ], summary: "", question: "", reason: "Click stop")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(input: Self.input("continue agent bubble")) { _ in }

        XCTAssertEqual(result.outcome, .failed)
        XCTAssertTrue(result.summary.contains("cannot control WhisperBubble"))
        XCTAssertTrue(provider.requests.isEmpty)
        XCTAssertTrue(executor.executedActions.isEmpty)
    }

    func testChromeInitialAppWithMissingDOMFailsAdapterUnavailableBeforeSelfControl() async {
        let observer = FakeComputerUseObserver(observations: [Self.whisperBubbleObservation()])
        let provider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .actions, actions: [
                ComputerUseAgentAction(action: "click", elementID: 7, label: "Stop")
            ], summary: "", question: "", reason: "Click stop")
        ])
        let executor = FakeComputerUseExecutor()
        let loop = ComputerUseAgentLoop(provider: provider, observer: observer, executor: executor)

        let result = await loop.start(input: Self.chromeInput("open Gmail agent bubble")) { _ in }

        XCTAssertEqual(result.outcome, .failed)
        XCTAssertTrue(result.summary.contains("Chrome adapter is unavailable"))
        XCTAssertTrue(provider.requests.isEmpty)
        XCTAssertTrue(executor.executedActions.isEmpty)
    }

    func testAskUserAndFailedProviderDecisionsStopWithoutExecuting() async {
        let askObserver = FakeComputerUseObserver(observations: [Self.observation()])
        let askProvider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .askUser, actions: [], summary: "", question: "Which account?", reason: "")
        ])
        let askExecutor = FakeComputerUseExecutor()
        let askLoop = ComputerUseAgentLoop(provider: askProvider, observer: askObserver, executor: askExecutor)

        let askResult = await askLoop.start(input: Self.input()) { _ in }

        XCTAssertEqual(askResult.outcome, .askUser)
        XCTAssertEqual(askResult.question, "Which account?")
        XCTAssertTrue(askExecutor.executedActions.isEmpty)

        let failObserver = FakeComputerUseObserver(observations: [Self.observation()])
        let failProvider = FakeComputerUseProvider(decisions: [
            ComputerUseAgentDecision(kind: .failed, actions: [], summary: "", question: "", reason: "No matching control")
        ])
        let failExecutor = FakeComputerUseExecutor()
        let failLoop = ComputerUseAgentLoop(provider: failProvider, observer: failObserver, executor: failExecutor)

        let failResult = await failLoop.start(input: Self.input()) { _ in }

        XCTAssertEqual(failResult.outcome, .failed)
        XCTAssertEqual(failResult.failureReason, "No matching control")
        XCTAssertTrue(failExecutor.executedActions.isEmpty)
    }

    func testProviderJSONDecodingSupportsActionsAndLegacySteps() throws {
        let decision = try ComputerUseAgentDecision.decodeJSON(
            """
            {
              "status": "actions",
              "summary": "",
              "question": "",
              "reason": "Open dropdown",
              "actions": [
                {
                  "action": "doubleclick",
                  "element_id": 12,
                  "label": "Card type",
                  "text": "",
                  "value": "",
                  "key": "",
                  "direction": "",
                  "x": 0,
                  "y": 0,
                  "dx": 0,
                  "dy": 0,
                  "seconds": 0,
                  "path": []
                }
              ]
            }
            """
        )

        XCTAssertEqual(decision.kind, .actions)
        XCTAssertEqual(decision.actions.first?.action, "double_click")
        XCTAssertEqual(decision.actions.first?.elementID, 12)

        let legacy = try ComputerUseAgentDecision.decodeJSON(
            """
            {
              "steps": [
                {
                  "action": "press",
                  "control_id": 0,
                  "label": "",
                  "value": "",
                  "key": "Enter",
                  "direction": ""
                }
              ]
            }
            """
        )

        XCTAssertEqual(legacy.kind, .actions)
        XCTAssertEqual(legacy.actions.first?.action, "press_key")
        XCTAssertEqual(legacy.actions.first?.key, "return")
    }

    func testOpenAIResponsesOutputTextKeepsDuplicateMessagesAsOneCandidate() throws {
        let decisionJSON = """
        {"status":"actions","actions":[{"action":"focus","element_id":65,"label":"Address and search bar","text":"","value":"","key":"","direction":"","x":0,"y":0,"dx":0,"dy":0,"seconds":0,"path":[]}],"summary":"","question":"","reason":"Search from the address bar."}
        """
        let response: [String: Any] = [
            "output": [
                [
                    "type": "reasoning",
                    "summary": []
                ],
                [
                    "type": "message",
                    "phase": "commentary",
                    "content": [
                        [
                            "type": "output_text",
                            "text": decisionJSON
                        ]
                    ]
                ],
                [
                    "type": "message",
                    "phase": "final_answer",
                    "content": [
                        [
                            "type": "output_text",
                            "text": decisionJSON
                        ]
                    ]
                ]
            ]
        ]

        let candidates = OpenAIResponsesOutputTextDecoder.candidates(from: response)

        XCTAssertEqual(candidates, [decisionJSON])
        let decision = try ComputerUseAgentDecision.decodeJSON(candidates[0])
        XCTAssertEqual(decision.kind, .actions)
        XCTAssertEqual(decision.actions.first?.elementID, 65)
    }

    func testOpenAIResponsesOutputTextPrefersFinalAnswerCandidate() {
        let decisionJSON = """
        {"status":"done","actions":[],"summary":"Done","question":"","reason":""}
        """
        let response: [String: Any] = [
            "output": [
                [
                    "type": "message",
                    "phase": "commentary",
                    "content": [
                        [
                            "type": "output_text",
                            "text": "working"
                        ]
                    ]
                ],
                [
                    "type": "message",
                    "phase": "final_answer",
                    "content": [
                        [
                            "type": "output_text",
                            "text": decisionJSON
                        ]
                    ]
                ]
            ]
        ]

        XCTAssertEqual(OpenAIResponsesOutputTextDecoder.candidates(from: response).first, decisionJSON)
    }

    func testOpenAIComputerUseAgentInputAttachesScreenshotAsImagePart() {
        let request = Self.providerRequestWithScreenshot(base64Data: "abc123")

        let input = ComputerUseAgentPromptBuilder.openAIResponsesInput(for: request)
        let content = input.first?["content"] as? [[String: Any]]
        let textPart = content?.first(where: { $0["type"] as? String == "input_text" })
        let imagePart = content?.first(where: { $0["type"] as? String == "input_image" })

        XCTAssertEqual(input.first?["role"] as? String, "user")
        XCTAssertNotNil(textPart)
        XCTAssertFalse((textPart?["text"] as? String ?? "").contains("abc123"))
        XCTAssertEqual(
            imagePart?["image_url"] as? String,
            "data:image/jpeg;base64,abc123"
        )
    }

    func testProviderRequestIncludesGoalState() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 16)))
        let goalState = ComputerUseGoalState(
            rawTranscript: "book a flight from Pune to Delhi for next Friday agent bubble",
            now: now,
            calendar: calendar
        )
        let request = ComputerUseAgentProviderRequest(
            goal: "book a flight from Pune to Delhi for next Friday agent bubble",
            goalState: goalState,
            commandWord: "bubble",
            turnIndex: 0,
            maxTurns: 10,
            appContext: AppContext(
                name: "Chrome",
                bundleIdentifier: "com.google.Chrome",
                processIdentifier: nil
            ),
            observation: Self.observation(),
            previousActionResult: nil
        )

        let dictionary = request.dictionaryValue(includeScreenshotData: false)
        let goalStateDictionary = try XCTUnwrap(dictionary["goal_state"] as? [String: Any])
        let constraints = try XCTUnwrap(goalStateDictionary["constraints"] as? [[String: Any]])

        XCTAssertEqual(goalStateDictionary["task_type"] as? String, "flight_search")
        XCTAssertTrue(constraints.contains { $0["name"] as? String == "origin" && $0["value"] as? String == "Pune" })
        XCTAssertTrue(constraints.contains { $0["name"] as? String == "destination" && $0["value"] as? String == "Delhi" })
        XCTAssertTrue(constraints.contains { $0["name"] as? String == "date" && $0["value"] as? String == "2026-06-19" })
    }

    func testGeminiComputerUseAgentInputAttachesScreenshotAsInlineDataPart() {
        let request = Self.providerRequestWithScreenshot(base64Data: "xyz789")

        let parts = ComputerUseAgentPromptBuilder.geminiParts(for: request)
        let textPart = parts.first?["text"] as? String
        let imagePart = parts.compactMap { $0["inlineData"] as? [String: String] }.first

        XCTAssertFalse((textPart ?? "").contains("xyz789"))
        XCTAssertEqual(imagePart?["mimeType"], "image/jpeg")
        XCTAssertEqual(imagePart?["data"], "xyz789")
    }

    func testActionNormalizationAndKeyMapping() {
        XCTAssertEqual(
            ComputerUseAgentAction(action: "set value", elementID: 3, text: "Alice")
                .normalized()?.action,
            "set_value"
        )
        XCTAssertEqual(
            ComputerUseAgentAction(action: "press", key: "Arrow Down")
                .normalized()?.key,
            "down"
        )
        XCTAssertEqual(
            ComputerUseAgentAction(action: "double-click")
                .normalized()?.action,
            "double_click"
        )
    }

    func testActionSequencerTargetsSubmitKeyToPreviousKeyboardField() {
        let actions = [
            ComputerUseAgentAction(
                action: "type",
                elementID: 13,
                label: "Address and search bar",
                text: "https://www.google.com/travel/flights"
            ),
            ComputerUseAgentAction(action: "press_key", key: "return")
        ]

        let sequenced = ComputerUseActionSequencer.targetedKeyPresses(in: actions)

        XCTAssertEqual(sequenced[1].elementID, 13)
        XCTAssertEqual(sequenced[1].label, "Address and search bar")
    }

    func testStableElementIDRegistryKeepsIDsWithinLoop() {
        let registry = ComputerUseElementIDRegistry()
        let first = registry.stableID(for: "AXButton|submit|x:1 y:2 w:3 h:4|0.1")
        let second = registry.stableID(for: "AXButton|submit|x:1 y:2 w:3 h:4|0.1")
        let third = registry.stableID(for: "AXButton|cancel|x:5 y:2 w:3 h:4|0.2")

        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, third)
    }

    private static func input(
        _ text: String = "select credit card type dropdown computer bubble",
        routinePrior: String? = nil
    ) -> ComputerUseAgentInput {
        ComputerUseAgentInput(
            rawTranscript: text,
            commandWord: "bubble",
            appContext: AppContext(
                name: "Safari",
                bundleIdentifier: "com.apple.Safari",
                processIdentifier: nil
            ),
            routinePrior: routinePrior
        )
    }

    private static func chromeInput(_ text: String) -> ComputerUseAgentInput {
        ComputerUseAgentInput(
            rawTranscript: text,
            commandWord: "bubble",
            appContext: AppContext(
                name: "Google Chrome",
                bundleIdentifier: "com.google.Chrome",
                processIdentifier: nil
            )
        )
    }

    private static func geminiInput(_ text: String) -> ComputerUseAgentInput {
        ComputerUseAgentInput(
            rawTranscript: text,
            commandWord: "bubble",
            appContext: AppContext(
                name: "Gemini",
                bundleIdentifier: "com.google.GeminiMacOS",
                processIdentifier: nil
            )
        )
    }

    private static func geminiObservation(promptExecutable: Bool) -> ComputerUseObservation {
        let windowNode = ComputerUseAccessibilityNode(
            id: 1,
            parentID: nil,
            depth: 0,
            role: "AXWindow",
            label: "Gemini - Azure Boards Time Tracking Extensions",
            title: "Gemini - Azure Boards Time Tracking Extensions",
            placeholder: "",
            valuePreview: nil,
            frameDescription: "x:0 y:96 w:1470 h:827",
            isFocused: false,
            isSelected: false,
            isHidden: false,
            isSettable: false,
            actions: ["AXRaise"]
        )
        let newChatNode = ComputerUseAccessibilityNode(
            id: 13,
            parentID: 1,
            depth: 8,
            role: "AXButton",
            label: "New chat",
            title: "",
            placeholder: "",
            valuePreview: nil,
            frameDescription: "x:24 y:807 w:168 h:31",
            isFocused: false,
            isSelected: false,
            isHidden: false,
            isSettable: false,
            actions: ["AXPress"]
        )
        let promptNode = ComputerUseAccessibilityNode(
            id: 1056,
            parentID: 1,
            depth: 5,
            role: "AXTextArea",
            label: "Ask Gemini",
            title: "",
            placeholder: "",
            valuePreview: nil,
            frameDescription: "x:515 y:116 w:594 h:30",
            isFocused: false,
            isSelected: false,
            isHidden: false,
            isSettable: true,
            actions: ["AXShowMenu"]
        )
        var controls = [
            ComputerUseControlDescriptor(
                id: newChatNode.id,
                label: newChatNode.label,
                role: newChatNode.role,
                valuePreview: newChatNode.valuePreview,
                frameDescription: newChatNode.frameDescription,
                nearbyText: [],
                isSettable: newChatNode.isSettable,
                actions: newChatNode.actions
            )
        ]
        if promptExecutable {
            controls.append(
                ComputerUseControlDescriptor(
                    id: promptNode.id,
                    label: promptNode.label,
                    role: promptNode.role,
                    valuePreview: promptNode.valuePreview,
                    frameDescription: promptNode.frameDescription,
                    nearbyText: [],
                    isSettable: promptNode.isSettable,
                    actions: promptNode.actions
                )
            )
        }

        return ComputerUseObservation(
            turnIndex: 0,
            capturedAt: Date(timeIntervalSince1970: 0),
            appName: "Gemini",
            bundleIdentifier: "com.google.GeminiMacOS",
            windowTitle: "Gemini - Azure Boards Time Tracking Extensions",
            focusedElementID: nil,
            controls: controls,
            nodes: [windowNode, newChatNode, promptNode],
            visibleText: [
                "Gemini - Azure Boards Time Tracking Extensions",
                "New chat",
                "Ask Gemini"
            ],
            webSemantics: nil,
            screenshot: nil,
            diff: .empty
        )
    }

    private static func providerRequestWithScreenshot(base64Data: String) -> ComputerUseAgentProviderRequest {
        ComputerUseAgentProviderRequest(
            goal: "book a flight to Delhi next Friday agent bubble",
            commandWord: "bubble",
            turnIndex: 0,
            maxTurns: 8,
            appContext: AppContext(
                name: "Chrome",
                bundleIdentifier: "com.google.Chrome",
                processIdentifier: nil
            ),
            observation: Self.observation(
                screenshot: ComputerUseScreenshot(
                    path: "/tmp/screen.jpg",
                    mimeType: "image/jpeg",
                    base64Data: base64Data,
                    width: 1200,
                    height: 800
                )
            ),
            previousActionResult: nil
        )
    }

    private static func observation(
        focusedElementID: Int? = nil,
        webSemantics: ComputerUseWebSemanticObservation? = nil,
        screenshot: ComputerUseScreenshot? = nil
    ) -> ComputerUseObservation {
        let node = ComputerUseAccessibilityNode(
            id: focusedElementID ?? 1,
            parentID: nil,
            depth: 0,
            role: "AXButton",
            label: "Menu",
            title: "Menu",
            placeholder: "",
            valuePreview: nil,
            frameDescription: "x:1 y:2 w:100 h:30",
            isFocused: focusedElementID != nil,
            isSelected: false,
            isHidden: false,
            isSettable: false,
            actions: ["AXPress"]
        )

        return ComputerUseObservation(
            turnIndex: 0,
            capturedAt: Date(timeIntervalSince1970: 0),
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            windowTitle: "Example",
            focusedElementID: focusedElementID,
            controls: [
                ComputerUseControlDescriptor(
                    id: node.id,
                    label: node.label,
                    role: node.role,
                    valuePreview: node.valuePreview,
                    frameDescription: node.frameDescription,
                    nearbyText: [],
                    isSettable: node.isSettable,
                    actions: node.actions
                )
            ],
            nodes: [node],
            visibleText: ["Menu"],
            webSemantics: webSemantics,
            screenshot: screenshot,
            diff: .empty
        )
    }

    private static func observationWithControl(id: Int, label: String) -> ComputerUseObservation {
        let control = ComputerUseControlDescriptor(
            id: id,
            label: label,
            role: "AXButton",
            valuePreview: nil,
            frameDescription: "x:1 y:2 w:100 h:30",
            nearbyText: [label],
            isSettable: false,
            actions: ["AXPress"]
        )
        let node = ComputerUseAccessibilityNode(
            id: id,
            parentID: nil,
            depth: 0,
            role: control.role,
            label: label,
            title: label,
            placeholder: "",
            valuePreview: nil,
            frameDescription: control.frameDescription,
            isFocused: false,
            isSelected: false,
            isHidden: false,
            isSettable: false,
            actions: control.actions
        )
        return ComputerUseObservation(
            turnIndex: 0,
            capturedAt: Date(timeIntervalSince1970: 0),
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            windowTitle: "Filters",
            focusedElementID: nil,
            controls: [control],
            nodes: [node],
            visibleText: [label],
            webSemantics: nil,
            screenshot: nil,
            diff: .empty
        )
    }

    private static func whisperBubbleObservation() -> ComputerUseObservation {
        let node = ComputerUseAccessibilityNode(
            id: 7,
            parentID: nil,
            depth: 0,
            role: "AXButton",
            label: "Stop",
            title: "",
            placeholder: "",
            valuePreview: nil,
            frameDescription: "x:10 y:10 w:24 h:24",
            isFocused: false,
            isSelected: false,
            isHidden: false,
            isSettable: false,
            actions: ["AXPress"]
        )

        return ComputerUseObservation(
            turnIndex: 0,
            capturedAt: Date(timeIntervalSince1970: 0),
            appName: "WhisperBubble",
            bundleIdentifier: "com.mukul.WhisperBubble",
            windowTitle: "",
            focusedElementID: nil,
            controls: [
                ComputerUseControlDescriptor(
                    id: node.id,
                    label: node.label,
                    role: node.role,
                    valuePreview: node.valuePreview,
                    frameDescription: node.frameDescription,
                    nearbyText: [],
                    isSettable: node.isSettable,
                    actions: node.actions
                )
            ],
            nodes: [node],
            visibleText: ["Taking Action", "Stop"],
            webSemantics: nil,
            screenshot: nil,
            diff: .empty
        )
    }

    private static func webPage(url: String) -> ComputerUseWebPage {
        ComputerUseWebPage(
            url: url,
            title: "Fixture",
            isLoading: false,
            viewport: ComputerUseWebViewport(
                width: 1200,
                height: 800,
                scrollX: 0,
                scrollY: 0,
                deviceScaleFactor: 2
            )
        )
    }

    private static func webButton(id: Int, accessibleName: String) -> ComputerUseWebSemanticNode {
        ComputerUseWebSemanticNode(
            id: id,
            stableKey: "button:\(accessibleName)",
            role: "button",
            tag: "button",
            type: "",
            accessibleName: accessibleName,
            label: "",
            placeholder: "",
            title: "",
            alt: "",
            textPreview: accessibleName,
            valuePreview: "",
            rect: nil,
            cssVisibility: "visible",
            cssDisplay: "block",
            cssPointerEvents: "auto",
            isFocused: false,
            isChecked: false,
            isSelected: false,
            isDisabled: false,
            isReadOnly: false,
            isRequired: false,
            domPath: "body button",
            iframePath: "",
            shadowPath: "",
            nearbyText: [],
            formContext: [],
            actions: [.click, .focus]
        )
    }

    private static func webNode(id: Int, accessibleName: String) -> ComputerUseWebSemanticNode {
        ComputerUseWebSemanticNode(
            id: id,
            stableKey: "input:\(accessibleName)",
            role: "textbox",
            tag: "input",
            type: "search",
            accessibleName: accessibleName,
            label: "",
            placeholder: accessibleName,
            title: "",
            alt: "",
            textPreview: "",
            valuePreview: "",
            rect: nil,
            cssVisibility: "visible",
            cssDisplay: "block",
            cssPointerEvents: "auto",
            isFocused: false,
            isChecked: false,
            isSelected: false,
            isDisabled: false,
            isReadOnly: false,
            isRequired: false,
            domPath: "body input",
            iframePath: "",
            shadowPath: "",
            nearbyText: [],
            formContext: [],
            actions: [.focus, .type, .setValue]
        )
    }

    private static func googleFlightsObservation() -> ComputerUseObservation {
        let destination = ComputerUseWebSemanticNode(
            id: 254,
            stableKey: "input:Where to?",
            role: "combobox",
            tag: "input",
            type: "",
            accessibleName: "Where to?",
            label: "",
            placeholder: "",
            title: "",
            alt: "",
            textPreview: "",
            valuePreview: "",
            rect: nil,
            cssVisibility: "visible",
            cssDisplay: "block",
            cssPointerEvents: "auto",
            isFocused: false,
            isChecked: false,
            isSelected: false,
            isDisabled: false,
            isReadOnly: false,
            isRequired: false,
            domPath: "body input.destination",
            iframePath: "",
            shadowPath: "",
            nearbyText: ["Departure", "Return"],
            formContext: ["Where from?", "Pune", "Where to?"],
            actions: [.focus, .select, .pressKey, .type, .setValue]
        )
        let tripType = ComputerUseWebSemanticNode(
            id: 255,
            stableKey: "div:Round trip",
            role: "combobox",
            tag: "div",
            type: "",
            accessibleName: "Round trip",
            label: "",
            placeholder: "",
            title: "",
            alt: "",
            textPreview: "Round trip",
            valuePreview: "",
            rect: nil,
            cssVisibility: "visible",
            cssDisplay: "block",
            cssPointerEvents: "auto",
            isFocused: false,
            isChecked: false,
            isSelected: false,
            isDisabled: false,
            isReadOnly: false,
            isRequired: false,
            domPath: "body div.trip-type",
            iframePath: "",
            shadowPath: "",
            nearbyText: [],
            formContext: [],
            actions: [.focus, .select, .pressKey]
        )
        return Self.observation(
            webSemantics: ComputerUseWebSemanticObservation(
                status: .connected,
                page: ComputerUseWebPage(
                    url: "https://www.google.com/travel/flights",
                    title: "Find Cheap Flights Worldwide and Book your Ticket - Google Flights",
                    isLoading: false,
                    viewport: ComputerUseWebViewport(
                        width: 1470,
                        height: 740,
                        scrollX: 0,
                        scrollY: 0,
                        deviceScaleFactor: 2
                    )
                ),
                activeElementID: nil,
                nodes: [destination, tripType],
                visibleText: [
                    "Flights",
                    "Where from?",
                    "Pune",
                    "Where to?",
                    "Departure",
                    "Return",
                    "Explore"
                ]
            )
        )
    }
}

@MainActor
private final class FakeComputerUseProvider: ComputerUseAgentProvider {
    var decisions: [ComputerUseAgentDecision]
    var pendingErrors: [Error] = []
    var finalizationResult: ResultDisplaySpec?
    var autoResponseIDs = false
    private(set) var requests: [ComputerUseAgentProviderRequest] = []
    private(set) var finalizationRequests: [ComputerUseResultFinalizationRequest] = []

    init(decisions: [ComputerUseAgentDecision]) {
        self.decisions = decisions
    }

    func nextStep(for request: ComputerUseAgentProviderRequest) async throws -> ComputerUseAgentDecision {
        requests.append(request)
        if !pendingErrors.isEmpty {
            throw pendingErrors.removeFirst()
        }
        var decision: ComputerUseAgentDecision
        if decisions.isEmpty {
            decision = ComputerUseAgentDecision(
                kind: .done,
                actions: [],
                summary: "Done",
                question: "",
                reason: ""
            )
        } else {
            decision = decisions.removeFirst()
        }
        if autoResponseIDs {
            decision.providerResponseID = "resp-\(requests.count - 1)"
        }
        return decision
    }

    func finalizeResult(for request: ComputerUseResultFinalizationRequest) async throws -> ResultDisplaySpec? {
        finalizationRequests.append(request)
        return finalizationResult
    }
}

@MainActor
private final class FakeComputerUseObserver: ComputerUseObserving {
    let observations: [ComputerUseObservation]
    private(set) var captureCount = 0

    init(observations: [ComputerUseObservation]) {
        self.observations = observations
    }

    func captureComputerUseObservation(
        idRegistry: ComputerUseElementIDRegistry,
        previousActionResult: ComputerUseActionExecutionBatch?
    ) async -> ComputerUseObservation {
        let index = min(captureCount, observations.count - 1)
        captureCount += 1
        return observations[index]
    }
}

@MainActor
private final class FakeComputerUseExecutor: ComputerUseActionExecuting {
    private var batches: [ComputerUseActionExecutionBatch]
    private(set) var executedActions: [[ComputerUseAgentAction]] = []

    init(batches: [ComputerUseActionExecutionBatch] = []) {
        self.batches = batches
    }

    func executeComputerUseActions(
        _ actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation
    ) async -> ComputerUseActionExecutionBatch {
        executedActions.append(actions)
        if !batches.isEmpty {
            return batches.removeFirst()
        }
        return ComputerUseActionExecutionBatch(
            results: actions.map {
                ComputerUseActionExecutionResult(action: $0, succeeded: true, message: "OK")
            }
        )
    }
}
