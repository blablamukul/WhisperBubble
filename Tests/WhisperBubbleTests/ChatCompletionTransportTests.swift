import XCTest
@testable import WhisperBubble

final class ChatCompletionTransportTests: XCTestCase {
    func testAzureTransportBuildsChatCompletionRequestWithAuthHeaders() throws {
        let transport = AzureChatCompletionTransport(
            config: CodexProxyConfig(
                baseURL: URL(string: "https://example.openai.azure.com/openai/deployments/test")!,
                apiKey: "secret",
                transcriptionApiVersion: "2025-04-01-preview"
            ),
            model: "gpt-test"
        )

        let request = try transport.makeRequest(
            payload: ["model": "gpt-test", "messages": []],
            operation: "rewrite"
        )

        XCTAssertEqual(request.provider, "azure")
        XCTAssertEqual(request.model, "gpt-test")
        XCTAssertEqual(request.request.httpMethod, "POST")
        XCTAssertEqual(request.request.url?.absoluteString, "https://example.openai.azure.com/openai/deployments/test/chat/completions")
        XCTAssertEqual(request.request.value(forHTTPHeaderField: "api-key"), "secret")
        XCTAssertEqual(request.request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        XCTAssertEqual(request.request.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testAzureTransportExtractsStringMessageContent() throws {
        let transport = AzureChatCompletionTransport(
            config: CodexProxyConfig(
                baseURL: URL(string: "http://127.0.0.1:37373/openai/v1")!,
                apiKey: nil,
                transcriptionApiVersion: "2025-04-01-preview"
            ),
            model: "gpt-test"
        )
        let data = Data(
            """
            {
              "choices": [
                { "message": { "content": "{\\"text\\":\\"Hello\\"}" } }
              ]
            }
            """.utf8
        )

        XCTAssertEqual(try transport.extractContent(from: data), "{\"text\":\"Hello\"}")
    }

    func testGeminiTransportBuildsGenerateContentRequest() throws {
        let transport = GeminiChatCompletionTransport(
            model: "gemini-test",
            configuredAPIKey: "gemini-secret"
        )

        let request = try transport.makeRequest(
            payload: ["contents": []],
            operation: "rewrite"
        )

        XCTAssertEqual(request.provider, "gemini")
        XCTAssertEqual(request.model, "gemini-test")
        XCTAssertEqual(request.request.httpMethod, "POST")
        XCTAssertEqual(
            request.request.url?.absoluteString,
            "https://generativelanguage.googleapis.com/v1beta/models/gemini-test:generateContent?key=gemini-secret"
        )
        XCTAssertEqual(request.request.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testGeminiTransportExtractsFirstTextPart() throws {
        let transport = GeminiChatCompletionTransport(
            model: "gemini-test",
            configuredAPIKey: "gemini-secret"
        )
        let data = Data(
            """
            {
              "candidates": [
                {
                  "content": {
                    "parts": [
                      { "text": "{\\"text\\":\\"Hello from Gemini\\"}" }
                    ]
                  }
                }
              ]
            }
            """.utf8
        )

        XCTAssertEqual(try transport.extractContent(from: data), "{\"text\":\"Hello from Gemini\"}")
    }

    func testAzureRequestBodyGoldensForRewriteRouteAndComputerUseAgent() throws {
        let transport = AzureChatCompletionTransport(
            config: CodexProxyConfig(
                baseURL: URL(string: "https://example.openai.azure.com/openai/deployments/test")!,
                apiKey: "secret",
                transcriptionApiVersion: "2025-04-01-preview"
            ),
            model: "gpt-test"
        )

        for fixture in azurePayloadFixtures() {
            let request = try transport.makeRequest(payload: fixture.payload, operation: fixture.operation)

            XCTAssertEqual(request.provider, "azure")
            XCTAssertEqual(request.model, "gpt-test")
            XCTAssertEqual(
                try canonicalJSONString(from: request.request.httpBody),
                try canonicalJSONString(from: fixture.payload),
                "Unexpected Azure body shape for \(fixture.operation)"
            )
        }
    }

    func testGeminiRequestBodyGoldensForRewriteRouteAndComputerUseAgent() throws {
        let transport = GeminiChatCompletionTransport(
            model: "gemini-test",
            configuredAPIKey: "gemini-secret"
        )

        for fixture in geminiPayloadFixtures() {
            let request = try transport.makeRequest(payload: fixture.payload, operation: fixture.operation)

            XCTAssertEqual(request.provider, "gemini")
            XCTAssertEqual(request.model, "gemini-test")
            XCTAssertEqual(
                try canonicalJSONString(from: request.request.httpBody),
                try canonicalJSONString(from: fixture.payload),
                "Unexpected Gemini body shape for \(fixture.operation)"
            )
        }
    }

    private func azurePayloadFixtures() -> [(operation: String, payload: [String: Any])] {
        [
            (
                operation: "rewrite",
                payload: [
                    "model": "gpt-test",
                    "messages": [
                        ["role": "system", "content": "Rewrite transcript."],
                        ["role": "user", "content": "hello"]
                    ],
                    "response_format": [
                        "type": "json_schema",
                        "json_schema": [
                            "name": "whisper_bubble_rewrite",
                            "schema": [
                                "type": "object",
                                "properties": [
                                    "text": ["type": "string"]
                                ],
                                "required": ["text"],
                                "additionalProperties": false
                            ]
                        ]
                    ]
                ]
            ),
            (
                operation: "intent_route",
                payload: [
                    "model": "gpt-test",
                    "messages": [
                        ["role": "system", "content": "Route intent."],
                        ["role": "user", "content": "What time is the meeting"]
                    ],
                    "response_format": [
                        "type": "json_schema",
                        "json_schema": [
                            "name": "whisper_bubble_intent_router",
                            "schema": [
                                "type": "object",
                                "properties": [
                                    "kind": ["type": "string"],
                                    "text": ["type": "string"]
                                ],
                                "required": ["kind", "text"],
                                "additionalProperties": false
                            ]
                        ]
                    ]
                ]
            ),
            (
                operation: "computer_use_agent",
                payload: [
                    "model": "gpt-test",
                    "input": [
                        ["role": "user", "content": [["type": "input_text", "text": "Open the first result"]]]
                    ],
                    "instructions": "Plan one local action.",
                    "reasoning": ["effort": "medium"],
                    "text": [
                        "format": [
                            "type": "json_schema",
                            "name": "whisper_bubble_computer_use_agent",
                            "schema": [
                                "type": "object",
                                "properties": [
                                    "status": ["type": "string"],
                                    "actions": ["type": "array", "items": ["type": "object"]]
                                ],
                                "required": ["status", "actions"],
                                "additionalProperties": false
                            ]
                        ]
                    ]
                ]
            )
        ]
    }

    private func geminiPayloadFixtures() -> [(operation: String, payload: [String: Any])] {
        [
            (
                operation: "rewrite",
                payload: [
                    "contents": [
                        [
                            "role": "user",
                            "parts": [["text": "Rewrite transcript.\nhello"]]
                        ]
                    ],
                    "generationConfig": [
                        "responseMimeType": "application/json",
                        "responseSchema": [
                            "type": "object",
                            "properties": [
                                "text": ["type": "string"]
                            ],
                            "required": ["text"]
                        ]
                    ]
                ]
            ),
            (
                operation: "intent_route",
                payload: [
                    "contents": [
                        [
                            "role": "user",
                            "parts": [["text": "Route intent.\nWhat time is the meeting"]]
                        ]
                    ],
                    "generationConfig": [
                        "responseMimeType": "application/json",
                        "responseSchema": [
                            "type": "object",
                            "properties": [
                                "kind": ["type": "string"],
                                "text": ["type": "string"]
                            ],
                            "required": ["kind", "text"]
                        ]
                    ]
                ]
            ),
            (
                operation: "computer_use_agent",
                payload: [
                    "contents": [
                        [
                            "role": "user",
                            "parts": [["text": "Open the first result"]]
                        ]
                    ],
                    "systemInstruction": [
                        "parts": [["text": "Plan one local action."]]
                    ],
                    "generationConfig": [
                        "responseMimeType": "application/json",
                        "responseSchema": [
                            "type": "object",
                            "properties": [
                                "status": ["type": "string"],
                                "actions": ["type": "array", "items": ["type": "object"]]
                            ],
                            "required": ["status", "actions"]
                        ],
                        "thinkingConfig": ["thinkingLevel": "medium"]
                    ]
                ]
            )
        ]
    }

    private func canonicalJSONString(from body: Data?) throws -> String {
        guard let body else {
            XCTFail("Expected request body")
            return ""
        }
        let object = try JSONSerialization.jsonObject(with: body)
        return try canonicalJSONString(fromJSONObject: object)
    }

    private func canonicalJSONString(from payload: [String: Any]) throws -> String {
        try canonicalJSONString(fromJSONObject: payload)
    }

    private func canonicalJSONString(fromJSONObject object: Any) throws -> String {
        let data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.sortedKeys]
        )
        return String(data: data, encoding: .utf8) ?? ""
    }
}
