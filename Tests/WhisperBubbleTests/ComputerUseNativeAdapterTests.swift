import XCTest
@testable import WhisperBubble

final class ComputerUseNativeAdapterTests: XCTestCase {
    // MARK: - Selector routing

    func testGeminiNativeToolModelDetection() {
        XCTAssertTrue(ComputerUseProviderSelector.usesNativeGeminiComputerUseTool("gemini-3.5-flash"))
        XCTAssertTrue(ComputerUseProviderSelector.usesNativeGeminiComputerUseTool("gemini-4.0-pro"))
        XCTAssertTrue(
            ComputerUseProviderSelector.usesNativeGeminiComputerUseTool("gemini-2.5-computer-use-preview-10-2025")
        )
        XCTAssertFalse(ComputerUseProviderSelector.usesNativeGeminiComputerUseTool("gemini-3.1-flash-lite"))
        XCTAssertFalse(ComputerUseProviderSelector.usesNativeGeminiComputerUseTool(""))
    }

    func testOpenAINativeToolModelDetection() {
        XCTAssertTrue(ComputerUseProviderSelector.usesNativeOpenAIComputerUseTool("computer-use-preview"))
        XCTAssertTrue(ComputerUseProviderSelector.usesNativeOpenAIComputerUseTool("gpt-5.5-computer-use"))
        XCTAssertFalse(ComputerUseProviderSelector.usesNativeOpenAIComputerUseTool("gpt-5.5"))
    }

    @MainActor
    func testSelectorPicksAdapterPerProviderAndModel() {
        var settings = testSettings()
        let config = CodexProxyConfig(
            baseURL: URL(string: "https://example.com")!,
            apiKey: "key",
            transcriptionApiVersion: "2026-01-01"
        )

        settings.computerUseProvider = .anthropic
        XCTAssertTrue(
            ComputerUseProviderSelector.makeProvider(settings: settings, codexConfig: config)
                is AnthropicNativeComputerUseProvider
        )

        settings.computerUseProvider = .gemini
        settings.geminiComputerUseModelName = "gemini-3.5-flash"
        XCTAssertTrue(
            ComputerUseProviderSelector.makeProvider(settings: settings, codexConfig: config)
                is GeminiNativeComputerUseProvider
        )

        settings.geminiComputerUseModelName = "gemini-3.1-flash-lite"
        XCTAssertTrue(
            ComputerUseProviderSelector.makeProvider(settings: settings, codexConfig: config)
                is GenericJSONComputerUseAgentProvider
        )

        settings.computerUseProvider = .azureOpenAI
        settings.azureComputerUseModelName = "computer-use-preview"
        XCTAssertTrue(
            ComputerUseProviderSelector.makeProvider(settings: settings, codexConfig: config)
                is OpenAINativeComputerUseProvider
        )

        settings.azureComputerUseModelName = "gpt-5.5"
        XCTAssertTrue(
            ComputerUseProviderSelector.makeProvider(settings: settings, codexConfig: config)
                is GenericJSONComputerUseAgentProvider
        )

        // The toggle forces the generic contract, except for Claude which is
        // native-only.
        settings.computerUseNativeTools = false
        settings.azureComputerUseModelName = "computer-use-preview"
        XCTAssertTrue(
            ComputerUseProviderSelector.makeProvider(settings: settings, codexConfig: config)
                is GenericJSONComputerUseAgentProvider
        )
        settings.computerUseProvider = .anthropic
        XCTAssertTrue(
            ComputerUseProviderSelector.makeProvider(settings: settings, codexConfig: config)
                is AnthropicNativeComputerUseProvider
        )
    }

    // MARK: - Final-text decisions

    func testFinalTextDecisionHeuristics() {
        let question = ComputerUseNativeContextBuilder.decision(
            fromFinalText: "Which account should I use?"
        )
        XCTAssertEqual(question.kind, .askUser)
        XCTAssertEqual(question.question, "Which account should I use?")

        let confirmation = ComputerUseNativeContextBuilder.decision(fromFinalText: "Opened Safari.")
        XCTAssertEqual(confirmation.kind, .done)
        XCTAssertEqual(confirmation.resultKind, .confirmation)

        let answer = ComputerUseNativeContextBuilder.decision(
            fromFinalText: "The cheapest flight is Indigo 6E-204 at 7:10 AM for ₹4,890.\nSecond: Air India at ₹5,140."
        )
        XCTAssertEqual(answer.kind, .done)
        XCTAssertEqual(answer.resultKind, .answer)

        let empty = ComputerUseNativeContextBuilder.decision(fromFinalText: "  ")
        XCTAssertEqual(empty.kind, .failed)
    }

    func testFinalTextHonorsGenericJSONContract() {
        let decision = ComputerUseNativeContextBuilder.decision(
            fromFinalText: """
            ```json
            {"status": "done", "summary": "Booked", "result_kind": "confirmation"}
            ```
            """
        )
        XCTAssertEqual(decision.kind, .done)
        XCTAssertEqual(decision.summary, "Booked")
    }

    // MARK: - OpenAI mapping

    func testOpenAIComputerCallParsing() {
        let response: [String: Any] = [
            "id": "resp_123",
            "output": [
                ["type": "reasoning", "summary": []],
                [
                    "type": "computer_call",
                    "call_id": "call_9",
                    "action": ["type": "click", "x": 312, "y": 208, "button": "left"],
                    "pending_safety_checks": []
                ]
            ]
        ]
        let parsed = OpenAINativeComputerUseProvider.parseResponse(response)
        XCTAssertEqual(parsed.decision.kind, .actions)
        XCTAssertEqual(parsed.decision.actions, [ComputerUseAgentAction(action: "click", x: 312, y: 208)])
        XCTAssertEqual(parsed.decision.providerResponseID, "resp_123")
        XCTAssertEqual(parsed.computerCallID, "call_9")
    }

    func testOpenAISafetyChecksForceConfirmReason() {
        let response: [String: Any] = [
            "id": "resp_1",
            "output": [[
                "type": "computer_call",
                "call_id": "call_1",
                "action": ["type": "click", "x": 5, "y": 6],
                "pending_safety_checks": [[
                    "id": "sc_1",
                    "code": "malicious_instructions",
                    "message": "Sensitive purchase step detected."
                ]]
            ]]
        ]
        let parsed = OpenAINativeComputerUseProvider.parseResponse(response)
        XCTAssertTrue(parsed.decision.reason.lowercased().contains("confirm"))
        XCTAssertEqual(parsed.pendingSafetyChecks.count, 1)
    }

    func testOpenAIMessageOnlyResponseBecomesDone() {
        let response: [String: Any] = [
            "id": "resp_2",
            "output": [[
                "type": "message",
                "content": [["type": "output_text", "text": "Done. The form was submitted."]]
            ]]
        ]
        let parsed = OpenAINativeComputerUseProvider.parseResponse(response)
        XCTAssertEqual(parsed.decision.kind, .done)
        XCTAssertNil(parsed.computerCallID)
    }

    func testOpenAIKeypressAndScrollMapping() {
        let keypress = ComputerUseNativeActionMapper.fromOpenAI(
            ["type": "keypress", "keys": ["CTRL", "C"]]
        )
        XCTAssertEqual(keypress?.normalizedAction, "press_key")
        XCTAssertEqual(keypress?.key, "ctrl+c")

        let scroll = ComputerUseNativeActionMapper.fromOpenAI(
            ["type": "scroll", "x": 100, "y": 200, "scroll_x": 0, "scroll_y": 240]
        )
        XCTAssertEqual(scroll?.normalizedAction, "scroll")
        XCTAssertEqual(scroll?.dy ?? 0, 30, accuracy: 0.01)

        XCTAssertNil(ComputerUseNativeActionMapper.fromOpenAI(["type": "move", "x": 1, "y": 2]))
    }

    func testOpenAIFreshTurnPayloadAndChainedPayload() {
        let request = providerRequest(previousResponseID: nil)
        let fresh = OpenAINativeComputerUseProvider.requestPayload(
            for: request,
            modelName: "computer-use-preview",
            lastComputerCallID: nil,
            acknowledgedSafetyChecks: []
        )
        let freshInput = fresh["input"] as? [[String: Any]]
        XCTAssertEqual(freshInput?.first?["role"] as? String, "user")
        XCTAssertNil(fresh["previous_response_id"])

        let chainedRequest = providerRequest(previousResponseID: "resp_7")
        let chained = OpenAINativeComputerUseProvider.requestPayload(
            for: chainedRequest,
            modelName: "computer-use-preview",
            lastComputerCallID: "call_3",
            acknowledgedSafetyChecks: []
        )
        XCTAssertEqual(chained["previous_response_id"] as? String, "resp_7")
        let chainedInput = chained["input"] as? [[String: Any]]
        XCTAssertEqual(chainedInput?.first?["type"] as? String, "computer_call_output")
        XCTAssertEqual(chainedInput?.first?["call_id"] as? String, "call_3")
    }

    // MARK: - Anthropic mapping

    func testAnthropicToolUseParsing() {
        let response: [String: Any] = [
            "stop_reason": "tool_use",
            "content": [
                ["type": "text", "text": "Clicking the search field."],
                [
                    "type": "tool_use",
                    "id": "toolu_1",
                    "name": "computer",
                    "input": ["action": "left_click", "coordinate": [640, 360]]
                ]
            ]
        ]
        let parsed = AnthropicNativeComputerUseProvider.parseResponse(response)
        XCTAssertEqual(parsed.decision.kind, .actions)
        XCTAssertEqual(parsed.decision.actions, [ComputerUseAgentAction(action: "click", x: 640, y: 360)])
        XCTAssertEqual(parsed.toolUseID, "toolu_1")
        XCTAssertEqual(parsed.decision.reason, "Clicking the search field.")
    }

    func testAnthropicActionMappings() {
        let key = ComputerUseNativeActionMapper.fromAnthropic(["action": "key", "text": "Return"])
        XCTAssertEqual(key?.normalizedAction, "press_key")
        XCTAssertEqual(key?.key, "return")

        let combo = ComputerUseNativeActionMapper.fromAnthropic(["action": "key", "text": "cmd+shift+t"])
        XCTAssertEqual(combo?.key, "cmd+shift+t")

        let drag = ComputerUseNativeActionMapper.fromAnthropic([
            "action": "left_click_drag",
            "start_coordinate": [10, 20],
            "coordinate": [30, 40]
        ])
        XCTAssertEqual(drag?.path, [
            ComputerUsePoint(x: 10, y: 20),
            ComputerUsePoint(x: 30, y: 40)
        ])

        let scroll = ComputerUseNativeActionMapper.fromAnthropic([
            "action": "scroll",
            "coordinate": [500, 400],
            "scroll_direction": "down",
            "scroll_amount": 3
        ])
        XCTAssertEqual(scroll?.direction, "down")
        XCTAssertNil(ComputerUseNativeActionMapper.fromAnthropic(["action": "cursor_position"]))
    }

    func testAnthropicTranscriptTrimmingKeepsRecentImagesOnly() {
        func imageMessage() -> [String: Any] {
            [
                "role": "user",
                "content": [[
                    "type": "image",
                    "source": ["type": "base64", "media_type": "image/jpeg", "data": "aGk="]
                ]]
            ]
        }
        let trimmed = AnthropicNativeComputerUseProvider.trimmedTranscript(
            (0..<6).map { _ in imageMessage() },
            maxImages: 2,
            maxMessages: 16
        )
        let imageCount = trimmed
            .compactMap { $0["content"] as? [[String: Any]] }
            .flatMap { $0 }
            .filter { ($0["type"] as? String) == "image" }
            .count
        XCTAssertEqual(imageCount, 2)
    }

    // MARK: - Gemini mapping

    func testGeminiCoordinateDenormalization() {
        let actions = ComputerUseNativeActionMapper.fromGemini(
            name: "click",
            arguments: ["x": 500, "y": 250],
            screenshotWidth: 1728,
            screenshotHeight: 1080
        )
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].x, 864, accuracy: 0.01)
        XCTAssertEqual(actions[0].y, 270, accuracy: 0.01)
    }

    func testGeminiTypeTextAtExpandsToClickTypeEnter() {
        let actions = ComputerUseNativeActionMapper.fromGemini(
            name: "type_text_at",
            arguments: ["x": 100, "y": 100, "text": "pune", "press_enter": true],
            screenshotWidth: 1000,
            screenshotHeight: 1000
        )
        XCTAssertEqual(actions.map(\.normalizedAction), ["click", "type", "press_key"])
        XCTAssertEqual(actions[1].text, "pune")
        XCTAssertEqual(actions[2].key, "return")
    }

    func testGeminiHotkeyAndNavigateMapping() {
        let hotkey = ComputerUseNativeActionMapper.fromGemini(
            name: "hotkey",
            arguments: ["keys": ["Control", "A"]],
            screenshotWidth: 0,
            screenshotHeight: 0
        )
        XCTAssertEqual(hotkey.first?.key, "ctrl+a")

        let navigate = ComputerUseNativeActionMapper.fromGemini(
            name: "navigate",
            arguments: ["url": "https://apple.com"],
            screenshotWidth: 0,
            screenshotHeight: 0
        )
        XCTAssertEqual(navigate.first?.normalizedAction, "navigate")
        XCTAssertEqual(navigate.first?.text, "https://apple.com")
    }

    func testGeminiSafetyDecisionRequiresConfirmation() {
        let response: [String: Any] = [
            "id": "interaction_5",
            "steps": [[
                "type": "function_call",
                "id": "call_22",
                "name": "click",
                "arguments": [
                    "x": 60,
                    "y": 100,
                    "intent": "Submit the order",
                    "safety_decision": [
                        "decision": "require_confirmation",
                        "explanation": "This click completes a purchase."
                    ]
                ]
            ]]
        ]
        let parsed = GeminiNativeComputerUseProvider.parseResponse(
            response,
            screenshot: screenshot(width: 1000, height: 1000)
        )
        XCTAssertEqual(parsed.decision.kind, .actions)
        XCTAssertTrue(parsed.requiresConfirmation)
        XCTAssertTrue(parsed.decision.reason.contains("Confirm"))
        XCTAssertEqual(parsed.functionCallID, "call_22")
        XCTAssertEqual(parsed.functionCallName, "click")
        XCTAssertEqual(parsed.decision.providerResponseID, "interaction_5")
    }

    func testGeminiTextOnlyResponseBecomesDone() {
        let response: [String: Any] = [
            "id": "interaction_6",
            "steps": [[
                "type": "model_output",
                "content": [["type": "text", "text": "The flight search is complete."]]
            ]]
        ]
        let parsed = GeminiNativeComputerUseProvider.parseResponse(response, screenshot: nil)
        XCTAssertEqual(parsed.decision.kind, .done)
        XCTAssertNil(parsed.functionCallID)
    }

    func testGeminiChainedPayloadCarriesFunctionResultAndSafetyAck() {
        let request = providerRequest(previousResponseID: "interaction_9")
        let payload = GeminiNativeComputerUseProvider.requestPayload(
            for: request,
            modelName: "gemini-3.5-flash",
            lastFunctionCallID: "call_1",
            lastFunctionCallName: "click",
            safetyAcknowledged: true
        )
        XCTAssertEqual(payload["previous_interaction_id"] as? String, "interaction_9")
        let input = payload["input"] as? [[String: Any]]
        XCTAssertEqual(input?.first?["type"] as? String, "function_result")
        XCTAssertEqual(input?.first?["call_id"] as? String, "call_1")
        let resultParts = input?.first?["result"] as? [[String: Any]]
        let resultText = resultParts?.first?["text"] as? String ?? ""
        XCTAssertTrue(resultText.contains("safety_acknowledgement"))
    }

    func testNormalizedKeyCombo() {
        XCTAssertEqual(ComputerUseNativeActionMapper.normalizedKeyCombo("Control+A"), "ctrl+a")
        XCTAssertEqual(ComputerUseNativeActionMapper.normalizedKeyCombo("Enter"), "return")
        XCTAssertEqual(ComputerUseNativeActionMapper.normalizedKeyCombo("Super+L"), "cmd+l")
        XCTAssertEqual(ComputerUseNativeActionMapper.normalizedKeyCombo("ArrowDown"), "down")
    }

    // MARK: - Helpers

    private func testSettings() -> LLMSettings {
        LLMSettings(
            provider: .azureOpenAI,
            azureModelName: LLMSettings.defaultAzureModelName,
            geminiModelName: LLMSettings.defaultGeminiModelName,
            computerUseProvider: .azureOpenAI,
            azureComputerUseModelName: LLMSettings.defaultAzureComputerUseModelName,
            geminiComputerUseModelName: LLMSettings.defaultGeminiComputerUseModelName,
            azureComputerUseReasoningEffort: .medium,
            geminiComputerUseThinkingLevel: .medium,
            computerUseFullAccess: false,
            geminiAPIKey: "key"
        )
    }

    private func screenshot(width: Int, height: Int) -> ComputerUseScreenshot {
        ComputerUseScreenshot(
            path: nil,
            mimeType: "image/jpeg",
            base64Data: "aGk=",
            width: width,
            height: height,
            coordinateScale: 1
        )
    }

    private func providerRequest(previousResponseID: String?) -> ComputerUseAgentProviderRequest {
        ComputerUseAgentProviderRequest(
            goal: "open apple.com computer bubble",
            commandWord: "bubble",
            turnIndex: 1,
            maxTurns: 12,
            appContext: AppContext(name: "Safari", bundleIdentifier: "com.apple.Safari", processIdentifier: nil),
            observation: ComputerUseObservation(
                turnIndex: 1,
                capturedAt: Date(timeIntervalSince1970: 1_700_000_000),
                appName: "Safari",
                bundleIdentifier: "com.apple.Safari",
                windowTitle: "Start Page",
                focusedElementID: nil,
                controls: [],
                nodes: [],
                visibleText: [],
                screenshot: screenshot(width: 1470, height: 956),
                diff: .empty
            ),
            previousActionResult: nil,
            previousResponseID: previousResponseID
        )
    }
}
