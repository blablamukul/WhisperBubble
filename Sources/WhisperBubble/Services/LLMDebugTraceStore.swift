import Foundation

enum LLMDebugTraceStore {
    static func writeRequest(
        operation: String,
        provider: String,
        model: String,
        requestPayload: [String: Any]
    ) -> URL? {
        write(
            stage: "request_started",
            operation: operation,
            provider: provider,
            model: model,
            requestPayload: requestPayload
        )
    }

    static func writeResponse(
        to traceURL: URL?,
        operation: String,
        provider: String,
        model: String,
        requestPayload: [String: Any],
        responseStatus: Int,
        responseData: Data,
        attemptCount: Int = 1
    ) -> URL? {
        write(
            stage: "response_received",
            operation: operation,
            provider: provider,
            model: model,
            requestPayload: requestPayload,
            responseStatus: responseStatus,
            responseData: responseData,
            attemptCount: attemptCount,
            traceURL: traceURL
        )
    }

    static func writeError(
        to traceURL: URL?,
        operation: String,
        provider: String,
        model: String,
        requestPayload: [String: Any],
        error: Error,
        attemptCount: Int = 1
    ) -> URL? {
        let nsError = error as NSError
        return write(
            stage: "request_failed",
            operation: operation,
            provider: provider,
            model: model,
            requestPayload: requestPayload,
            errorPayload: [
                "domain": nsError.domain,
                "code": nsError.code,
                "description": String(describing: error),
                "localized_description": error.localizedDescription
            ],
            attemptCount: attemptCount,
            traceURL: traceURL
        )
    }

    private static func write(
        stage: String,
        operation: String,
        provider: String,
        model: String,
        requestPayload: [String: Any],
        responseStatus: Int? = nil,
        responseData: Data? = nil,
        errorPayload: [String: Any]? = nil,
        attemptCount: Int = 1,
        traceURL: URL? = nil
    ) -> URL? {
        guard let directory = traceDirectory() else { return nil }

        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )

            let timestamp = ISO8601DateFormatter().string(from: Date())
            var trace: [String: Any] = [
                "timestamp": timestamp,
                "stage": stage,
                "operation": operation,
                "provider": provider,
                "model": model,
                "attempt_count": attemptCount,
                "request": requestPayload
            ]

            if let responseStatus, let responseData {
                trace["response"] = [
                    "status": responseStatus,
                    "bytes": responseData.count,
                    "body": String(data: responseData, encoding: .utf8) ?? ""
                ]
            }

            if let errorPayload {
                trace["error"] = errorPayload
            }

            let data = try JSONSerialization.data(
                withJSONObject: trace,
                options: [.prettyPrinted, .sortedKeys]
            )
            let url = traceURL ?? directory.appendingPathComponent(
                "\(safeFileComponent(timestamp))-\(safeFileComponent(operation))-\(UUID().uuidString.prefix(8)).json"
            )
            try data.write(to: url, options: .atomic)
            prune(directory: directory, keeping: 40)
            return url
        } catch {
            return nil
        }
    }

    private static func traceDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("com.mukul.WhisperBubble", isDirectory: true)
            .appendingPathComponent("LLMTraces", isDirectory: true)
    }

    private static func prune(directory: URL, keeping limit: Int) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let sorted = urls.sorted { lhs, rhs in
            let lhsDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rhsDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lhsDate > rhsDate
        }

        for url in sorted.dropFirst(limit) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func safeFileComponent(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return String(
            value.unicodeScalars.map { scalar in
                allowed.contains(scalar) ? Character(scalar) : "-"
            }
        )
    }
}
