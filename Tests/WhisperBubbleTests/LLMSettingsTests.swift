import XCTest
@testable import WhisperBubble

final class LLMSettingsTests: XCTestCase {
    func testComputerUseDefaultsUseCurrentModelFamilies() {
        XCTAssertEqual(LLMSettings.defaultAzureComputerUseModelName, "gpt-5.5")
        XCTAssertEqual(LLMSettings.defaultGeminiComputerUseModelName, "gemini-3.5-flash")
        XCTAssertFalse(LLMSettings.defaultGeminiComputerUseModelName.contains("2.5"))
    }

    func testComputerUseThinkingDefaultsAreProviderSpecific() {
        XCTAssertEqual(LLMSettings.defaultAzureComputerUseReasoningEffort, .medium)
        XCTAssertEqual(LLMSettings.defaultGeminiComputerUseThinkingLevel, .medium)
        XCTAssertFalse(LLMSettings.defaultComputerUseFullAccess)
        XCTAssertTrue(OpenAIReasoningEffort.allCases.contains(.xhigh))
        XCTAssertFalse(GeminiThinkingLevel.allCases.contains { $0.rawValue == "xhigh" })
    }
}
