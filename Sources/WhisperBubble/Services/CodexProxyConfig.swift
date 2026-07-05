import Foundation

struct CodexProxyConfig {
    let baseURL: URL
    let apiKey: String?
    let transcriptionApiVersion: String

    var realtimeURL: URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" ? "wss" : "ws"

        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = "/" + ([basePath, "realtime"].filter { !$0.isEmpty }.joined(separator: "/"))

        if isLocalCodexProxy {
            components.queryItems = [
                URLQueryItem(name: "api-version", value: transcriptionApiVersion),
                URLQueryItem(name: "intent", value: "transcription")
            ]
        } else {
            components.queryItems = [
                URLQueryItem(name: "model", value: "gpt-realtime-whisper")
            ]
        }
        return components.url!
    }

    private var isLocalCodexProxy: Bool {
        let host = baseURL.host(percentEncoded: false) ?? ""
        return host == "127.0.0.1" || host == "localhost"
    }

    static func load() -> CodexProxyConfig {
        load(
            configURL: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".codex/config.toml"),
            apiVersionURL: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".codex/realtime/azure-transcription-api-version.txt")
        )
    }

    static func load(
        configURL: URL,
        apiVersionURL: URL
    ) -> CodexProxyConfig {
        let fallback = URL(string: "http://127.0.0.1:37373/openai/v1")!

        guard let text = try? String(contentsOf: configURL, encoding: .utf8) else {
            return CodexProxyConfig(baseURL: fallback, apiKey: nil, transcriptionApiVersion: "2025-04-01-preview")
        }

        let realtimeBase = firstMatch(
            pattern: #"experimental_realtime_ws_base_url\s*=\s*"([^"]+)""#,
            in: text
        )
        let providerBase = firstMatch(
            pattern: #"base_url\s*=\s*"([^"]+)""#,
            in: text
        )
        let apiKey = firstMatch(
            pattern: #""api-key"\s*=\s*"([^"]+)""#,
            in: text
        )

        let url = URL(string: realtimeBase ?? providerBase ?? "") ?? fallback
        let apiVersion = (try? String(contentsOf: apiVersionURL, encoding: .utf8))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? "2025-04-01-preview"

        return CodexProxyConfig(baseURL: url, apiKey: apiKey, transcriptionApiVersion: apiVersion)
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: text)
        else {
            return nil
        }
        return String(text[valueRange])
    }
}

final class CodexProxyConfigProvider {
    private let configURL: URL
    private let apiVersionURL: URL
    private var cachedConfig: CodexProxyConfig
    private var cachedConfigModificationDate: Date?
    private var cachedAPIVersionModificationDate: Date?

    init(
        configURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/config.toml"),
        apiVersionURL: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/realtime/azure-transcription-api-version.txt")
    ) {
        self.configURL = configURL
        self.apiVersionURL = apiVersionURL
        self.cachedConfig = CodexProxyConfig.load(configURL: configURL, apiVersionURL: apiVersionURL)
        self.cachedConfigModificationDate = Self.modificationDate(for: configURL)
        self.cachedAPIVersionModificationDate = Self.modificationDate(for: apiVersionURL)
    }

    func current() -> CodexProxyConfig {
        cachedConfig
    }

    @discardableResult
    func refreshIfNeeded() -> CodexProxyConfig {
        let configDate = Self.modificationDate(for: configURL)
        let apiVersionDate = Self.modificationDate(for: apiVersionURL)
        guard configDate != cachedConfigModificationDate
            || apiVersionDate != cachedAPIVersionModificationDate
        else {
            return cachedConfig
        }

        cachedConfig = CodexProxyConfig.load(configURL: configURL, apiVersionURL: apiVersionURL)
        cachedConfigModificationDate = configDate
        cachedAPIVersionModificationDate = apiVersionDate
        return cachedConfig
    }

    private static func modificationDate(for url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }
}
