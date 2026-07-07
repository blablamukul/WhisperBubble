import Foundation
import Network
import OSLog

private let browserBridgeLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "BrowserBridge"
)

enum ComputerUseBrowserBridgeError: LocalizedError {
    case listenerUnavailable
    case nativeHostUnavailable
    case malformedResponse
    case requestTimedOut

    var errorDescription: String? {
        switch self {
        case .listenerUnavailable:
            "Chrome browser bridge listener is unavailable."
        case .nativeHostUnavailable:
            "Chrome native host is not connected."
        case .malformedResponse:
            "Chrome native host returned an invalid response."
        case .requestTimedOut:
            "Chrome native host request timed out."
        }
    }
}

private struct BrowserBridgeResponse: @unchecked Sendable {
    let dictionary: [String: Any]
}

@MainActor
final class ComputerUseBrowserBridge: BrowserSemanticObserving, BrowserActionExecuting, BrowserAutomationSessionManaging {
    static let defaultPort: UInt16 = 17654

    private let port: UInt16
    private let hostPolicyProvider: () -> ComputerUseBrowserHostPolicy
    private let fullAccessProvider: () -> Bool
    private var listener: NWListener?
    private var shouldRunListener = false
    private var listenerRetryTask: Task<Void, Never>?
    private var hostConnection: NWConnection?
    private var hostHeartbeatTask: Task<Void, Never>?
    private var pendingResponses: [String: CheckedContinuation<BrowserBridgeResponse, Error>] = [:]
    private var targetsByID: [Int: ComputerUseWebSemanticNode] = [:]
    private var automationSessionTabID: Int?
    private var automationSessionTab: ComputerUseBrowserTabDescriptor?

    var browserAdapterStatus: ComputerUseBrowserAdapterStatus {
        hostConnection == nil ? .unavailable : .connected
    }

    var browserAutomationSessionTab: ComputerUseBrowserTabDescriptor? {
        automationSessionTab
    }

    init(
        port: UInt16 = ComputerUseBrowserBridge.defaultPort,
        hostPolicyProvider: @escaping () -> ComputerUseBrowserHostPolicy,
        fullAccessProvider: @escaping () -> Bool
    ) {
        self.port = port
        self.hostPolicyProvider = hostPolicyProvider
        self.fullAccessProvider = fullAccessProvider
    }

    func start() {
        shouldRunListener = true
        startListenerIfNeeded()
    }

    private func startListenerIfNeeded() {
        guard shouldRunListener, listener == nil else { return }

        do {
            let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    self?.accept(connection)
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    self?.handleListenerState(state)
                }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            browserBridgeLogger.error("Failed to start browser bridge listener: \(error.localizedDescription, privacy: .public)")
            scheduleListenerRetry()
        }
    }

    func stop() {
        shouldRunListener = false
        listenerRetryTask?.cancel()
        listenerRetryTask = nil
        listener?.cancel()
        listener = nil
        hostHeartbeatTask?.cancel()
        hostHeartbeatTask = nil
        hostConnection?.cancel()
        hostConnection = nil
        pendingResponses.values.forEach { $0.resume(throwing: ComputerUseBrowserBridgeError.nativeHostUnavailable) }
        pendingResponses.removeAll()
        targetsByID = [:]
        automationSessionTabID = nil
        automationSessionTab = nil
    }

    func beginBrowserAutomationSession() async -> ComputerUseBrowserTabDescriptor? {
        guard await waitForHostConnection(timeoutNanoseconds: 2_000_000_000) else {
            browserBridgeLogger.error("Browser session unavailable: Chrome native host is not connected")
            return nil
        }

        do {
            let activeTab = try await tabDescriptor(
                for: ComputerUseBrowserNativeMessage(kind: .activeTab, fullAccess: fullAccessProvider())
            )
            let claimedTab = try await tabDescriptor(
                for: ComputerUseBrowserNativeMessage(
                    kind: .claimTab,
                    tabID: activeTab.tabID,
                    fullAccess: fullAccessProvider()
                )
            )
            automationSessionTabID = claimedTab.tabID
            automationSessionTab = claimedTab
            await beginBrowserVisualSession(tabID: claimedTab.tabID)
            return claimedTab
        } catch {
            browserBridgeLogger.error("Browser session claim failed: \(error.localizedDescription, privacy: .public)")
            do {
                let createdTab = try await tabDescriptor(
                    for: ComputerUseBrowserNativeMessage(
                        kind: .createTab,
                        url: "about:blank",
                        fullAccess: fullAccessProvider()
                    )
                )
                automationSessionTabID = createdTab.tabID
                automationSessionTab = createdTab
                await beginBrowserVisualSession(tabID: createdTab.tabID)
                return createdTab
            } catch {
                browserBridgeLogger.error("Browser session tab creation failed: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
    }

    func prepareBrowserAutomationSessionForObservation() async {
        guard let tabID = automationSessionTabID,
              hostConnection != nil
        else { return }

        do {
            automationSessionTab = try await tabDescriptor(
                for: ComputerUseBrowserNativeMessage(
                    kind: .activateTab,
                    tabID: tabID,
                    fullAccess: fullAccessProvider()
                )
            )
        } catch {
            browserBridgeLogger.error("Browser session activation failed: \(error.localizedDescription, privacy: .public)")
            automationSessionTabID = nil
            automationSessionTab = nil
        }
    }

    func endBrowserAutomationSession() {
        let tabID = automationSessionTabID
        automationSessionTabID = nil
        automationSessionTab = nil
        targetsByID = [:]
        if let tabID {
            Task { [weak self] in
                await self?.endBrowserVisualSession(tabID: tabID)
                // Hand the tab back: the extension drops its ownership claim
                // and removes the tab from the owned tab group. Without this,
                // finished or failed runs left tabs claimed forever.
                await self?.releaseClaimedTab(tabID: tabID)
            }
        }
    }

    private func releaseClaimedTab(tabID: Int) async {
        do {
            _ = try await sendRaw([
                "id": UUID().uuidString,
                "type": ComputerUseBrowserNativeMessageKind.releaseTab.rawValue,
                "tab_id": tabID,
                "full_access": fullAccessProvider()
            ], timeoutNanoseconds: 2_000_000_000)
        } catch {
            browserBridgeLogger.error("Browser tab release failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func handleListenerState(_ state: NWListener.State) {
        browserBridgeLogger.notice("Browser bridge listener state=\(String(describing: state), privacy: .public)")
        switch state {
        case .ready:
            listenerRetryTask?.cancel()
            listenerRetryTask = nil
        case .failed, .cancelled:
            listener = nil
            if shouldRunListener {
                scheduleListenerRetry()
            }
        default:
            break
        }
    }

    private func scheduleListenerRetry() {
        guard shouldRunListener, listenerRetryTask == nil else { return }
        listenerRetryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await MainActor.run {
                guard let self else { return }
                self.listenerRetryTask = nil
                self.startListenerIfNeeded()
            }
        }
    }

    func captureBrowserSemanticObservation(
        idRegistry: ComputerUseElementIDRegistry,
        previousActionResult: ComputerUseActionExecutionBatch?
    ) async -> ComputerUseWebSemanticObservation? {
        guard hostConnection != nil else { return nil }

        do {
            if let activePage = try await activeTabPage() {
                let status = hostPolicyProvider().status(
                    for: activePage.parsedURL,
                    fullAccess: fullAccessProvider()
                )
                guard status == .connected else {
                    targetsByID = [:]
                    return ComputerUseWebSemanticObservation(
                        status: status,
                        page: activePage,
                        activeElementID: nil,
                        nodes: [],
                        visibleText: [],
                        pageContent: nil
                    )
                }
            }

            let response = try await send(
                ComputerUseBrowserNativeMessage(
                    kind: .observeTab,
                    tabID: automationSessionTabID,
                    fullAccess: fullAccessProvider()
                )
            )
            guard let snapshot = BrowserDOMSnapshot(response: response) else {
                throw ComputerUseBrowserBridgeError.malformedResponse
            }
            let observation = BrowserDOMSnapshotNormalizer.normalize(
                snapshot,
                idRegistry: idRegistry,
                hostPolicy: hostPolicyProvider(),
                fullAccess: fullAccessProvider()
            )
            targetsByID = indexedTargets(from: observation.nodes)
            return observation
        } catch {
            browserBridgeLogger.error("Browser observation failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func executeBrowserSemanticActions(
        _ actions: [ComputerUseAgentAction],
        observation: ComputerUseWebSemanticObservation
    ) async -> ComputerUseActionExecutionBatch {
        guard hostConnection != nil else {
            return ComputerUseActionExecutionBatch(results: actions.map {
                ComputerUseActionExecutionResult(
                    action: $0,
                    succeeded: false,
                    message: ComputerUseBrowserBridgeError.nativeHostUnavailable.localizedDescription
                )
            })
        }

        let payloadActions = actions.map { browserPayload(for: $0) }
        do {
            var payload: [String: Any] = [
                "id": UUID().uuidString,
                "type": ComputerUseBrowserNativeMessageKind.executeActions.rawValue,
                "full_access": fullAccessProvider(),
                "actions": payloadActions
            ]
            if let automationSessionTabID {
                payload["tab_id"] = automationSessionTabID
            }
            let response = try await sendRaw(payload)
            let resultObject = (response["result"] as? [String: Any]) ?? response
            let resultDictionaries = resultObject["results"] as? [[String: Any]] ?? []
            let results = actions.enumerated().map { index, action in
                let dictionary = index < resultDictionaries.count ? resultDictionaries[index] : [:]
                return ComputerUseActionExecutionResult(
                    action: action,
                    succeeded: dictionary["succeeded"] as? Bool ?? false,
                    message: dictionary["message"] as? String ?? "No browser result"
                )
            }
            return ComputerUseActionExecutionBatch(results: results)
        } catch {
            return ComputerUseActionExecutionBatch(results: actions.map {
                ComputerUseActionExecutionResult(
                    action: $0,
                    succeeded: false,
                    message: error.localizedDescription
                )
            })
        }
    }

    private func accept(_ connection: NWConnection) {
        hostConnection?.cancel()
        hostHeartbeatTask?.cancel()
        hostHeartbeatTask = nil
        hostConnection = connection
        browserBridgeLogger.notice("Chrome native host connected to app bridge")
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                browserBridgeLogger.notice("Chrome native host connection state=\(String(describing: state), privacy: .public)")
                if case .failed = state {
                    self?.disconnectHostConnection(connection, reason: "connection failed: \(String(describing: state))")
                } else if case .cancelled = state {
                    self?.disconnectHostConnection(connection, reason: "connection cancelled")
                }
            }
        }
        connection.start(queue: .main)
        receiveLength(from: connection)
        startHostHeartbeat()
    }

    private func send(_ message: ComputerUseBrowserNativeMessage) async throws -> [String: Any] {
        try await sendRaw(message.dictionaryValue())
    }

    private func sendRaw(
        _ payload: [String: Any],
        timeoutNanoseconds: UInt64 = 10_000_000_000
    ) async throws -> [String: Any] {
        guard let connection = hostConnection else {
            throw ComputerUseBrowserBridgeError.nativeHostUnavailable
        }
        let id = payload["id"] as? String ?? UUID().uuidString
        var payload = payload
        payload["id"] = id
        let framed = try ComputerUseBrowserNativeMessageFramer.frame(payload)

        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNanoseconds)
            await MainActor.run {
                self?.pendingResponses.removeValue(forKey: id)?
                    .resume(throwing: ComputerUseBrowserBridgeError.requestTimedOut)
            }
        }

        defer { timeoutTask.cancel() }
        let response = try await withCheckedThrowingContinuation { continuation in
            pendingResponses[id] = continuation
            connection.send(content: framed, completion: .contentProcessed { [weak self] error in
                if let error {
                    Task { @MainActor in
                        self?.pendingResponses.removeValue(forKey: id)?.resume(throwing: error)
                    }
                }
            })
        }
        return response.dictionary
    }

    private func receiveLength(from connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                if isComplete || error != nil {
                    let reason = error.map { "receive length failed: \($0.localizedDescription)" }
                        ?? "receive length completed"
                    self.disconnectHostConnection(connection, reason: reason)
                    return
                }
                guard let data, data.count == 4 else {
                    self.receiveLength(from: connection)
                    return
                }
                let lengthBytes = Array(data)
                let length = Int(
                    UInt32(lengthBytes[0])
                    | UInt32(lengthBytes[1]) << 8
                    | UInt32(lengthBytes[2]) << 16
                    | UInt32(lengthBytes[3]) << 24
                )
                self.receiveBody(length: length, from: connection)
            }
        }
    }

    private func receiveBody(length: Int, from connection: NWConnection) {
        connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                if isComplete || error != nil {
                    let reason = error.map { "receive body failed: \($0.localizedDescription)" }
                        ?? "receive body completed"
                    self.disconnectHostConnection(connection, reason: reason)
                    return
                }
                defer {
                    self.receiveLength(from: connection)
                }
                guard let data, data.count == length,
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else {
                    browserBridgeLogger.error("Chrome native host returned malformed frame length=\(length, privacy: .public)")
                    return
                }
                self.handle(object)
            }
        }
    }

    private func handle(_ message: [String: Any]) {
        guard let id = message["id"] as? String,
              let continuation = pendingResponses.removeValue(forKey: id)
        else {
            return
        }
        continuation.resume(returning: BrowserBridgeResponse(dictionary: message))
    }

    private func disconnectHostConnection(_ connection: NWConnection? = nil, reason: String) {
        if let connection {
            guard connection === hostConnection else { return }
        }
        browserBridgeLogger.error("Chrome native host disconnected: \(reason, privacy: .public)")
        let connectionToCancel = connection ?? hostConnection
        connectionToCancel?.stateUpdateHandler = nil
        connectionToCancel?.cancel()
        hostHeartbeatTask?.cancel()
        hostHeartbeatTask = nil
        hostConnection = nil
        pendingResponses.values.forEach {
            $0.resume(throwing: ComputerUseBrowserBridgeError.nativeHostUnavailable)
        }
        pendingResponses.removeAll()
        targetsByID = [:]
        automationSessionTabID = nil
        automationSessionTab = nil
    }

    private func waitForHostConnection(timeoutNanoseconds: UInt64) async -> Bool {
        if hostConnection != nil { return true }
        browserBridgeLogger.notice("Waiting for Chrome native host before browser automation session")

        let deadline = Date().addingTimeInterval(TimeInterval(timeoutNanoseconds) / 1_000_000_000)
        while hostConnection == nil && Date() < deadline && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return hostConnection != nil
    }

    private func startHostHeartbeat() {
        hostHeartbeatTask?.cancel()
        hostHeartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard let self, !Task.isCancelled else { return }
                do {
                    let response = try await self.sendRaw(
                        ComputerUseBrowserNativeMessage(kind: .ping).dictionaryValue(),
                        timeoutNanoseconds: 5_000_000_000
                    )
                    guard response["type"] as? String == ComputerUseBrowserNativeMessageKind.pong.rawValue else {
                        throw ComputerUseBrowserBridgeError.malformedResponse
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    self.disconnectHostConnection(reason: "heartbeat failed: \(error.localizedDescription)")
                    return
                }
            }
        }
    }

    /// Polls the automation tab until its URL and title hold steady across
    /// consecutive samples (page has stopped navigating/re-titling), or
    /// `maxWait` elapses. Breaks out early when the host stops answering so a
    /// dead adapter cannot stall the loop.
    func waitForBrowserPageToSettle(maxWait: TimeInterval) async {
        let deadline = Date().addingTimeInterval(max(0.1, maxWait))
        var previous: String?
        while Date() < deadline {
            guard let page = ((try? await activeTabPage()) ?? nil) else { return }
            let current = "\(page.url)|\(page.title)"
            if let previous, previous == current {
                return
            }
            previous = current
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    private func activeTabPage() async throws -> ComputerUseWebPage? {
        let tab = try await tabDescriptor(
            for: ComputerUseBrowserNativeMessage(
                kind: .activeTab,
                tabID: automationSessionTabID,
                fullAccess: fullAccessProvider()
            )
        )
        guard !tab.url.isEmpty else {
            return nil
        }
        return ComputerUseWebPage(
            url: tab.url,
            title: tab.title,
            isLoading: false,
            viewport: ComputerUseWebViewport(
                width: 0,
                height: 0,
                scrollX: 0,
                scrollY: 0,
                deviceScaleFactor: 1
            )
        )
    }

    private func tabDescriptor(
        for message: ComputerUseBrowserNativeMessage
    ) async throws -> ComputerUseBrowserTabDescriptor {
        let response = try await send(message)
        guard let tab = ComputerUseBrowserTabDescriptor.tabs(from: response).first else {
            throw ComputerUseBrowserBridgeError.malformedResponse
        }
        return tab
    }

    private func beginBrowserVisualSession(tabID: Int) async {
        do {
            _ = try await sendRaw([
                "id": UUID().uuidString,
                "type": ComputerUseBrowserNativeMessageKind.beginVisualSession.rawValue,
                "tab_id": tabID,
                "full_access": fullAccessProvider()
            ], timeoutNanoseconds: 2_000_000_000)
        } catch {
            browserBridgeLogger.error("Browser visual session begin failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func endBrowserVisualSession(tabID: Int) async {
        do {
            _ = try await sendRaw([
                "id": UUID().uuidString,
                "type": ComputerUseBrowserNativeMessageKind.endVisualSession.rawValue,
                "tab_id": tabID,
                "full_access": fullAccessProvider()
            ], timeoutNanoseconds: 2_000_000_000)
        } catch {
            browserBridgeLogger.error("Browser visual session end failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func browserPayload(for action: ComputerUseAgentAction) -> [String: Any] {
        var payload = action.dictionaryValue()
        if let node = targetsByID[action.elementID] {
            payload["stable_key"] = node.stableKey
            payload["dom_path"] = node.domPath
            payload["iframe_path"] = node.iframePath
            payload["shadow_path"] = node.shadowPath
        }
        return payload
    }

    private func indexedTargets(
        from nodes: [ComputerUseWebSemanticNode]
    ) -> [Int: ComputerUseWebSemanticNode] {
        var indexed: [Int: ComputerUseWebSemanticNode] = [:]
        var duplicateCount = 0
        for node in nodes {
            guard indexed[node.id] == nil else {
                duplicateCount += 1
                continue
            }
            indexed[node.id] = node
        }
        if duplicateCount > 0 {
            browserBridgeLogger.error("Browser observation contained duplicate semantic IDs duplicates=\(duplicateCount, privacy: .public)")
        }
        return indexed
    }
}

private extension ComputerUseBrowserTabDescriptor {
    static func tabs(from response: [String: Any]) -> [ComputerUseBrowserTabDescriptor] {
        let tabObjects = response["tabs"] as? [[String: Any]]
            ?? (response["result"] as? [String: Any])?["tabs"] as? [[String: Any]]
            ?? []
        return tabObjects.compactMap(Self.init(dictionary:))
    }

    init?(dictionary: [String: Any]) {
        guard let tabID = dictionary["tab_id"] as? Int,
              let windowID = dictionary["window_id"] as? Int
        else {
            return nil
        }
        let rawGroupID = dictionary["group_id"] as? Int
        self.init(
            tabID: tabID,
            windowID: windowID,
            groupID: rawGroupID.flatMap { $0 >= 0 ? $0 : nil },
            url: dictionary["url"] as? String ?? "",
            title: dictionary["title"] as? String ?? "",
            isActive: dictionary["is_active"] as? Bool ?? false,
            isOwned: dictionary["is_owned"] as? Bool ?? false,
            ownershipToken: dictionary["ownership_token"] as? String
        )
    }
}

private extension BrowserDOMSnapshot {
    init?(response: [String: Any]) {
        let snapshot = response["snapshot"] as? [String: Any] ?? response
        guard let pageObject = snapshot["page"] as? [String: Any],
              let page = ComputerUseWebPage(dictionary: pageObject)
        else {
            return nil
        }

        let nodeObjects = snapshot["nodes"] as? [[String: Any]] ?? []
        let pageContent = (snapshot["page_content"] as? [String: Any])
            .flatMap(ComputerUseWebPageContent.init(dictionary:))
        self.init(
            page: page,
            nodes: nodeObjects.map(BrowserDOMNodeSnapshot.init(dictionary:)),
            visibleText: snapshot["visible_text"] as? [String] ?? [],
            pageContent: pageContent
        )
    }
}

private extension ComputerUseWebPageContent {
    init?(dictionary: [String: Any]) {
        let title = dictionary["title"] as? String ?? ""
        let text = dictionary["text"] as? String ?? ""
        let blockCount = Self.intValue(dictionary["block_count"])
        let characterCount = Self.intValue(dictionary["char_count"])
        let source = dictionary["source"] as? String ?? ""
        let content = ComputerUseWebPageContent(
            title: title,
            text: text,
            blockCount: blockCount,
            characterCount: characterCount,
            isTruncated: dictionary["truncated"] as? Bool ?? false,
            source: source
        )
        guard !content.isEmpty else { return nil }
        self = content
    }

    private static func intValue(_ value: Any?) -> Int {
        if let int = value as? Int { return int }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string) ?? 0 }
        return 0
    }
}

private extension ComputerUseWebPage {
    init?(dictionary: [String: Any]) {
        guard let url = dictionary["url"] as? String else { return nil }
        let viewportObject = dictionary["viewport"] as? [String: Any] ?? [:]
        self.init(
            url: url,
            title: dictionary["title"] as? String ?? "",
            isLoading: dictionary["is_loading"] as? Bool ?? false,
            viewport: ComputerUseWebViewport(
                width: Self.doubleValue(viewportObject["width"]),
                height: Self.doubleValue(viewportObject["height"]),
                scrollX: Self.doubleValue(viewportObject["scroll_x"]),
                scrollY: Self.doubleValue(viewportObject["scroll_y"]),
                deviceScaleFactor: Self.doubleValue(viewportObject["device_scale_factor"], defaultValue: 1)
            )
        )
    }

    private static func doubleValue(_ value: Any?, defaultValue: Double = 0) -> Double {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let number = value as? NSNumber { return number.doubleValue }
        return defaultValue
    }
}

private extension BrowserDOMNodeSnapshot {
    init(dictionary: [String: Any]) {
        let rectObject = dictionary["rect"] as? [String: Any]
        self.init(
            stableKey: dictionary["stable_key"] as? String ?? "",
            role: dictionary["role"] as? String ?? "",
            tag: dictionary["tag"] as? String ?? "",
            type: dictionary["type"] as? String ?? "",
            ariaLabel: dictionary["aria_label"] as? String ?? "",
            labelText: dictionary["label_text"] as? String ?? "",
            placeholder: dictionary["placeholder"] as? String ?? "",
            title: dictionary["title"] as? String ?? "",
            alt: dictionary["alt"] as? String ?? "",
            text: dictionary["text"] as? String ?? "",
            value: dictionary["value"] as? String ?? "",
            rect: rectObject.map {
                ComputerUseWebRect(
                    x: Self.doubleValue($0["x"]),
                    y: Self.doubleValue($0["y"]),
                    width: Self.doubleValue($0["width"]),
                    height: Self.doubleValue($0["height"])
                )
            },
            cssVisibility: dictionary["css_visibility"] as? String ?? "visible",
            cssDisplay: dictionary["css_display"] as? String ?? "block",
            cssPointerEvents: dictionary["css_pointer_events"] as? String ?? "auto",
            isFocused: dictionary["is_focused"] as? Bool ?? false,
            isChecked: dictionary["is_checked"] as? Bool ?? false,
            isSelected: dictionary["is_selected"] as? Bool ?? false,
            isDisabled: dictionary["is_disabled"] as? Bool ?? false,
            isReadOnly: dictionary["is_readonly"] as? Bool ?? false,
            isRequired: dictionary["is_required"] as? Bool ?? false,
            domPath: dictionary["dom_path"] as? String ?? "",
            iframePath: dictionary["iframe_path"] as? String ?? "",
            shadowPath: dictionary["shadow_path"] as? String ?? "",
            nearbyText: dictionary["nearby_text"] as? [String] ?? [],
            formContext: dictionary["form_context"] as? [String] ?? []
        )
    }

    private static func doubleValue(_ value: Any?) -> Double {
        if let double = value as? Double { return double }
        if let int = value as? Int { return Double(int) }
        if let number = value as? NSNumber { return number.doubleValue }
        return 0
    }
}
