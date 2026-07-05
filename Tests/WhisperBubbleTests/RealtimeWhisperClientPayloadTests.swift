import XCTest
@testable import WhisperBubble

final class RealtimeWhisperClientPayloadTests: XCTestCase {
    func testSessionUpdateIncludesLanguageHintWhenConfigured() throws {
        let transcription = try Self.transcription(from: RealtimeWhisperClient.sessionUpdatePayload(languageCode: "hi"))

        XCTAssertEqual(transcription["model"] as? String, "gpt-realtime-whisper")
        XCTAssertEqual(transcription["delay"] as? String, "low")
        XCTAssertEqual(transcription["language"] as? String, "hi")
        XCTAssertNil(transcription["prompt"])
    }

    func testSessionUpdateOmitsUnsupportedPromptForEnglish() throws {
        let transcription = try Self.transcription(from: RealtimeWhisperClient.sessionUpdatePayload(languageCode: "en"))

        XCTAssertEqual(transcription["language"] as? String, "en")
        XCTAssertNil(transcription["prompt"])
    }

    func testSessionUpdateOmitsLanguageHintForAutomaticLanguage() throws {
        let transcription = try Self.transcription(from: RealtimeWhisperClient.sessionUpdatePayload(languageCode: nil))

        XCTAssertNil(transcription["language"])
        XCTAssertNil(transcription["prompt"])
    }

    func testConfiguredLanguageCodesMapToRealtimeHints() {
        XCTAssertNil(TranscriptionLanguage.automatic.languageCode(customCode: ""))
        XCTAssertEqual(TranscriptionLanguage.english.languageCode(customCode: ""), "en")
        XCTAssertEqual(TranscriptionLanguage.hindi.languageCode(customCode: ""), "hi")
        XCTAssertEqual(TranscriptionLanguage.spanish.languageCode(customCode: ""), "es")
        XCTAssertEqual(TranscriptionLanguage.custom.languageCode(customCode: " mr "), "mr")
    }

    private static func transcription(from payload: [String: Any]) throws -> [String: Any] {
        let session = try XCTUnwrap(payload["session"] as? [String: Any])
        let audio = try XCTUnwrap(session["audio"] as? [String: Any])
        let input = try XCTUnwrap(audio["input"] as? [String: Any])
        return try XCTUnwrap(input["transcription"] as? [String: Any])
    }
}
