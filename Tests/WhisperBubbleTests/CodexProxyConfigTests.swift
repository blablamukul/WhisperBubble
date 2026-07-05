import XCTest
@testable import WhisperBubble

final class CodexProxyConfigTests: XCTestCase {
    func testProviderRefreshesWhenConfigModificationDateChanges() throws {
        let fixture = try ConfigFixture()
        defer { fixture.cleanup() }
        try fixture.write(
            config: #"base_url = "http://127.0.0.1:37373/openai/v1""#,
            apiVersion: "2025-04-01-preview",
            modificationDate: Date(timeIntervalSince1970: 100)
        )
        let provider = CodexProxyConfigProvider(
            configURL: fixture.configURL,
            apiVersionURL: fixture.apiVersionURL
        )

        XCTAssertEqual(provider.current().baseURL.absoluteString, "http://127.0.0.1:37373/openai/v1")

        try fixture.write(
            config: #"""
            experimental_realtime_ws_base_url = "https://example.openai.azure.com/openai/deployments/whisper"
            "api-key" = "new-key"
            """#,
            apiVersion: "2026-01-01-preview",
            modificationDate: Date(timeIntervalSince1970: 200)
        )

        let refreshed = provider.refreshIfNeeded()
        XCTAssertEqual(refreshed.baseURL.absoluteString, "https://example.openai.azure.com/openai/deployments/whisper")
        XCTAssertEqual(refreshed.apiKey, "new-key")
        XCTAssertEqual(refreshed.transcriptionApiVersion, "2026-01-01-preview")
    }

    func testProviderKeepsCachedConfigWhenModificationDateIsUnchanged() throws {
        let fixture = try ConfigFixture()
        defer { fixture.cleanup() }
        let unchangedDate = Date(timeIntervalSince1970: 300)
        try fixture.write(
            config: #"base_url = "http://127.0.0.1:37373/openai/v1""#,
            apiVersion: "2025-04-01-preview",
            modificationDate: unchangedDate
        )
        let provider = CodexProxyConfigProvider(
            configURL: fixture.configURL,
            apiVersionURL: fixture.apiVersionURL
        )

        try fixture.write(
            config: #"base_url = "http://127.0.0.1:47474/openai/v1""#,
            apiVersion: "2027-01-01-preview",
            modificationDate: unchangedDate
        )

        let cached = provider.refreshIfNeeded()
        XCTAssertEqual(cached.baseURL.absoluteString, "http://127.0.0.1:37373/openai/v1")
        XCTAssertEqual(cached.transcriptionApiVersion, "2025-04-01-preview")
    }

    func testLocalRealtimeURLUsesTranscriptionIntentAndAPIVersion() {
        let config = CodexProxyConfig(
            baseURL: URL(string: "http://127.0.0.1:37373/openai/v1")!,
            apiKey: nil,
            transcriptionApiVersion: "2026-01-01-preview"
        )

        XCTAssertEqual(
            config.realtimeURL.absoluteString,
            "ws://127.0.0.1:37373/openai/v1/realtime?api-version=2026-01-01-preview&intent=transcription"
        )
    }

    private struct ConfigFixture {
        let directory: URL
        let configURL: URL
        let apiVersionURL: URL

        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("WhisperBubbleConfigTests-\(UUID().uuidString)", isDirectory: true)
            configURL = directory.appendingPathComponent("config.toml")
            apiVersionURL = directory
                .appendingPathComponent("realtime", isDirectory: true)
                .appendingPathComponent("azure-transcription-api-version.txt")
            try FileManager.default.createDirectory(
                at: apiVersionURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        }

        func write(
            config: String,
            apiVersion: String,
            modificationDate: Date
        ) throws {
            try config.write(to: configURL, atomically: true, encoding: .utf8)
            try apiVersion.write(to: apiVersionURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes(
                [.modificationDate: modificationDate],
                ofItemAtPath: configURL.path
            )
            try FileManager.default.setAttributes(
                [.modificationDate: modificationDate],
                ofItemAtPath: apiVersionURL.path
            )
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
