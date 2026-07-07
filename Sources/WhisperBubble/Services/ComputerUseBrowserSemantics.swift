import Foundation

enum ComputerUseSemanticBackend: String, Equatable {
    case accessibility
    case chromeDOM = "chrome_dom"
    case screenshotFallback = "screenshot_fallback"
}

enum ComputerUseAdapterIndicator: String, Equatable {
    case chromeExtension = "chrome_extension"

    var title: String {
        switch self {
        case .chromeExtension:
            "Chrome"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .chromeExtension:
            "Using Chrome extension adapter"
        }
    }
}

enum ComputerUseBrowserAdapterStatus: String, Equatable {
    case unavailable
    case connected
    case hostApprovalRequired = "host_approval_required"
    case hostNotAllowed = "host_not_allowed"
    case hostBlocked = "host_blocked"
}

enum ComputerUseWebActionAffordance: String, Equatable, CaseIterable {
    case click
    case focus
    case type
    case setValue = "set_value"
    case select
    case check
    case uncheck
    case toggle
    case pressKey = "press_key"
    case scroll
}

@MainActor
protocol BrowserSemanticObserving: AnyObject {
    var browserAdapterStatus: ComputerUseBrowserAdapterStatus { get }

    func captureBrowserSemanticObservation(
        idRegistry: ComputerUseElementIDRegistry,
        previousActionResult: ComputerUseActionExecutionBatch?
    ) async -> ComputerUseWebSemanticObservation?
}

@MainActor
protocol BrowserActionExecuting: AnyObject {
    func executeBrowserSemanticActions(
        _ actions: [ComputerUseAgentAction],
        observation: ComputerUseWebSemanticObservation
    ) async -> ComputerUseActionExecutionBatch
}

@MainActor
protocol BrowserAutomationSessionManaging: AnyObject {
    var browserAutomationSessionTab: ComputerUseBrowserTabDescriptor? { get }

    func beginBrowserAutomationSession() async -> ComputerUseBrowserTabDescriptor?
    func prepareBrowserAutomationSessionForObservation() async
    func endBrowserAutomationSession()
}

struct ComputerUseBrowserHostPolicy: Equatable {
    var allowedHosts: Set<String>
    var blockedHosts: Set<String>
    var requiresPerHostApproval: Bool

    init(
        allowedHosts: Set<String> = [],
        blockedHosts: Set<String> = [],
        requiresPerHostApproval: Bool = true
    ) {
        self.allowedHosts = Set(allowedHosts.map(Self.normalizeHost))
        self.blockedHosts = Set(blockedHosts.map(Self.normalizeHost))
        self.requiresPerHostApproval = requiresPerHostApproval
    }

    func status(
        for pageURL: URL?,
        fullAccess: Bool = false
    ) -> ComputerUseBrowserAdapterStatus {
        guard let pageURL,
              let host = pageURL.host(percentEncoded: false).map(Self.normalizeHost),
              !host.isEmpty
        else {
            return .unavailable
        }

        if hostMatches(host, in: blockedHosts) {
            return .hostBlocked
        }
        if fullAccess || hostMatches(host, in: allowedHosts) {
            return .connected
        }
        if requiresPerHostApproval {
            return .hostApprovalRequired
        }
        if allowedHosts.isEmpty {
            return .connected
        }
        return .hostNotAllowed
    }

    private func hostMatches(_ host: String, in candidates: Set<String>) -> Bool {
        candidates.contains { candidate in
            host == candidate || host.hasSuffix(".\(candidate)")
        }
    }

    private static func normalizeHost(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
}

enum ComputerUseBrowserHostPolicyStore {
    private static let allowedHostsKey = "WhisperBubble.browserAdapter.allowedHosts"
    private static let blockedHostsKey = "WhisperBubble.browserAdapter.blockedHosts"

    static func load() -> ComputerUseBrowserHostPolicy {
        ComputerUseBrowserHostPolicy(
            allowedHosts: Set(UserDefaults.standard.stringArray(forKey: allowedHostsKey) ?? []),
            blockedHosts: Set(UserDefaults.standard.stringArray(forKey: blockedHostsKey) ?? [])
        )
    }

    static func allow(_ host: String) {
        let normalized = normalizeHost(host)
        guard !normalized.isEmpty else { return }
        var allowed = Set(UserDefaults.standard.stringArray(forKey: allowedHostsKey) ?? [])
        var blocked = Set(UserDefaults.standard.stringArray(forKey: blockedHostsKey) ?? [])
        allowed.insert(normalized)
        blocked.remove(normalized)
        UserDefaults.standard.set(Array(allowed).sorted(), forKey: allowedHostsKey)
        UserDefaults.standard.set(Array(blocked).sorted(), forKey: blockedHostsKey)
    }

    static func block(_ host: String) {
        let normalized = normalizeHost(host)
        guard !normalized.isEmpty else { return }
        var allowed = Set(UserDefaults.standard.stringArray(forKey: allowedHostsKey) ?? [])
        var blocked = Set(UserDefaults.standard.stringArray(forKey: blockedHostsKey) ?? [])
        blocked.insert(normalized)
        allowed.remove(normalized)
        UserDefaults.standard.set(Array(allowed).sorted(), forKey: allowedHostsKey)
        UserDefaults.standard.set(Array(blocked).sorted(), forKey: blockedHostsKey)
    }

    static func removeAllowed(_ host: String) {
        let normalized = normalizeHost(host)
        guard !normalized.isEmpty else { return }
        var allowed = Set(UserDefaults.standard.stringArray(forKey: allowedHostsKey) ?? [])
        allowed.remove(normalized)
        UserDefaults.standard.set(Array(allowed).sorted(), forKey: allowedHostsKey)
    }

    static func removeBlocked(_ host: String) {
        let normalized = normalizeHost(host)
        guard !normalized.isEmpty else { return }
        var blocked = Set(UserDefaults.standard.stringArray(forKey: blockedHostsKey) ?? [])
        blocked.remove(normalized)
        UserDefaults.standard.set(Array(blocked).sorted(), forKey: blockedHostsKey)
    }

    private static func normalizeHost(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
}

struct ComputerUseWebViewport: Equatable {
    let width: Double
    let height: Double
    let scrollX: Double
    let scrollY: Double
    let deviceScaleFactor: Double

    func dictionaryValue() -> [String: Any] {
        [
            "width": width,
            "height": height,
            "scroll_x": scrollX,
            "scroll_y": scrollY,
            "device_scale_factor": deviceScaleFactor
        ]
    }
}

struct ComputerUseWebRect: Equatable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    var frameDescription: String {
        "x:\(Int(x)) y:\(Int(y)) w:\(Int(width)) h:\(Int(height))"
    }

    func dictionaryValue() -> [String: Any] {
        [
            "x": x,
            "y": y,
            "width": width,
            "height": height,
            "frame": frameDescription
        ]
    }
}

struct ComputerUseWebPage: Equatable {
    let url: String
    let title: String
    let isLoading: Bool
    let viewport: ComputerUseWebViewport

    var parsedURL: URL? {
        URL(string: url)
    }

    func dictionaryValue() -> [String: Any] {
        [
            "url": url,
            "title": title,
            "is_loading": isLoading,
            "viewport": viewport.dictionaryValue()
        ]
    }
}

struct ComputerUseWebSemanticNode: Equatable {
    let id: Int
    let stableKey: String
    let role: String
    let tag: String
    let type: String
    let accessibleName: String
    let label: String
    let placeholder: String
    let title: String
    let alt: String
    let textPreview: String
    let valuePreview: String
    let rect: ComputerUseWebRect?
    let cssVisibility: String
    let cssDisplay: String
    let cssPointerEvents: String
    let isFocused: Bool
    let isChecked: Bool
    let isSelected: Bool
    let isDisabled: Bool
    let isReadOnly: Bool
    let isRequired: Bool
    let domPath: String
    let iframePath: String
    let shadowPath: String
    let nearbyText: [String]
    let formContext: [String]
    let actions: [ComputerUseWebActionAffordance]

    func dictionaryValue() -> [String: Any] {
        // Compact provider-facing serialization. Empty fields, default-false
        // state, default CSS, duplicated rect numbers, and DOM selector paths
        // are omitted: the provider targets nodes by id, so selector paths and
        // repeated empty fields were pure payload weight (a Google Flights
        // observation previously serialized 238 nodes at ~1.1KB each).
        var result: [String: Any] = [
            "id": id,
            "role": role
        ]
        if let tag = tag.nilIfBlank, tag != role {
            result["tag"] = tag
        }
        if let type = type.nilIfBlank {
            result["type"] = type
        }
        if let accessibleName = accessibleName.nilIfBlank {
            result["accessible_name"] = accessibleName
        }
        if let label = label.nilIfBlank, label != accessibleName {
            result["label"] = label
        }
        if let placeholder = placeholder.nilIfBlank, placeholder != accessibleName {
            result["placeholder"] = placeholder
        }
        if let title = title.nilIfBlank, title != accessibleName {
            result["title"] = title
        }
        if let alt = alt.nilIfBlank, alt != accessibleName {
            result["alt"] = alt
        }
        if let textPreview = textPreview.nilIfBlank {
            result["text_preview"] = textPreview
        }
        if let valuePreview = valuePreview.nilIfBlank {
            result["value_preview"] = valuePreview
        }
        if let rect {
            result["frame"] = rect.frameDescription
        }

        var state: [String] = []
        if isFocused { state.append("focused") }
        if isChecked { state.append("checked") }
        if isSelected { state.append("selected") }
        if isDisabled { state.append("disabled") }
        if isReadOnly { state.append("readonly") }
        if isRequired { state.append("required") }
        if !state.isEmpty {
            result["state"] = state
        }

        let hiddenByCSS = cssVisibility == "hidden"
            || cssDisplay == "none"
            || cssPointerEvents == "none"
        if hiddenByCSS {
            result["css_hidden"] = true
        }
        if let iframePath = iframePath.nilIfBlank {
            result["iframe_path"] = iframePath
        }
        if let shadowPath = shadowPath.nilIfBlank {
            result["shadow_path"] = shadowPath
        }
        if !nearbyText.isEmpty {
            result["nearby_text"] = nearbyText
        }
        if !formContext.isEmpty {
            result["form_context"] = formContext
        }
        if !actions.isEmpty {
            result["actions"] = actions.map(\.rawValue)
        }
        return result
    }
}

struct ComputerUseWebSemanticObservation: Equatable {
    let status: ComputerUseBrowserAdapterStatus
    let page: ComputerUseWebPage
    let activeElementID: Int?
    let nodes: [ComputerUseWebSemanticNode]
    let visibleText: [String]
    let pageContent: ComputerUseWebPageContent?

    init(
        status: ComputerUseBrowserAdapterStatus,
        page: ComputerUseWebPage,
        activeElementID: Int?,
        nodes: [ComputerUseWebSemanticNode],
        visibleText: [String],
        pageContent: ComputerUseWebPageContent? = nil
    ) {
        self.status = status
        self.page = page
        self.activeElementID = activeElementID
        self.nodes = nodes
        self.visibleText = visibleText
        self.pageContent = pageContent
    }

    var isActionable: Bool {
        status == .connected && nodes.contains { !$0.actions.isEmpty }
    }

    /// Provider payload node budget. Actionable nodes and the active element
    /// are kept first; context-only nodes fill the remainder.
    static let providerNodeBudget = 150

    func dictionaryValue() -> [String: Any] {
        [
            "backend": ComputerUseSemanticBackend.chromeDOM.rawValue,
            "status": status.rawValue,
            "page": page.dictionaryValue(),
            "active_element_id": activeElementID ?? 0,
            "nodes": prioritizedNodes(limit: Self.providerNodeBudget).map { $0.dictionaryValue() },
            "visible_text": visibleText,
            "page_content": pageContent?.dictionaryValue() ?? [:]
        ]
    }

    func prioritizedNodes(limit: Int) -> [ComputerUseWebSemanticNode] {
        guard nodes.count > limit else { return nodes }
        var selected: [ComputerUseWebSemanticNode] = []
        var seenIDs = Set<Int>()

        func take(_ node: ComputerUseWebSemanticNode) {
            guard selected.count < limit, seenIDs.insert(node.id).inserted else { return }
            selected.append(node)
        }

        for node in nodes where node.id == activeElementID || node.isFocused {
            take(node)
        }
        for node in nodes where !node.actions.isEmpty {
            take(node)
        }
        for node in nodes {
            take(node)
        }
        // Preserve document order so hierarchy context stays readable.
        let selectedIDs = seenIDs
        return nodes.filter { selectedIDs.contains($0.id) }
    }

    /// Slimmer copy for provider retry attempts after timeouts or oversized
    /// payload failures.
    func degraded(
        maxNodes: Int,
        includePageContent: Bool,
        actionableOnly: Bool
    ) -> ComputerUseWebSemanticObservation {
        let candidateNodes = actionableOnly
            ? nodes.filter { !$0.actions.isEmpty || $0.isFocused || $0.id == activeElementID }
            : nodes
        let trimmed = ComputerUseWebSemanticObservation(
            status: status,
            page: page,
            activeElementID: activeElementID,
            nodes: candidateNodes,
            visibleText: Array(visibleText.prefix(40)),
            pageContent: includePageContent ? pageContent : nil
        )
        return ComputerUseWebSemanticObservation(
            status: status,
            page: page,
            activeElementID: activeElementID,
            nodes: trimmed.prioritizedNodes(limit: maxNodes),
            visibleText: trimmed.visibleText,
            pageContent: trimmed.pageContent
        )
    }
}

struct ComputerUseWebPageContent: Equatable {
    let title: String
    let text: String
    let blockCount: Int
    let characterCount: Int
    let isTruncated: Bool
    let source: String

    var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func dictionaryValue() -> [String: Any] {
        [
            "title": title,
            "text": text,
            "block_count": blockCount,
            "char_count": characterCount,
            "truncated": isTruncated,
            "source": source
        ]
    }
}

enum ComputerUseBrowserNativeMessageKind: String, Equatable {
    case hello
    case hostReady = "host_ready"
    case ping
    case pong
    case listTabs = "list_tabs"
    case activeTab = "active_tab"
    case tabs
    case createTab = "create_tab"
    case claimTab = "claim_tab"
    case releaseTab = "release_tab"
    case createOwnedGroup = "create_owned_group"
    case activateTab = "activate_tab"
    case beginVisualSession = "begin_visual_session"
    case endVisualSession = "end_visual_session"
    case observeTab = "observe_tab"
    case domSnapshot = "dom_snapshot"
    case executeActions = "execute_actions"
    case actionResult = "action_result"
    case hostPermissionRequest = "host_permission_request"
    case hostPermissionDecision = "host_permission_decision"
    case error
}

struct ComputerUseBrowserTabDescriptor: Equatable {
    let tabID: Int
    let windowID: Int
    let groupID: Int?
    let url: String
    let title: String
    let isActive: Bool
    let isOwned: Bool
    let ownershipToken: String?

    func dictionaryValue() -> [String: Any] {
        [
            "tab_id": tabID,
            "window_id": windowID,
            "group_id": groupID ?? -1,
            "url": url,
            "title": title,
            "is_active": isActive,
            "is_owned": isOwned,
            "ownership_token": ownershipToken ?? ""
        ]
    }
}

struct ComputerUseBrowserNativeMessage: Equatable {
    let id: String
    let kind: ComputerUseBrowserNativeMessageKind
    let tabID: Int?
    let windowID: Int?
    let groupID: Int?
    let url: String?
    let host: String?
    let fullAccess: Bool
    let allowed: Bool?
    let reason: String?
    let tabs: [ComputerUseBrowserTabDescriptor]
    let actions: [ComputerUseAgentAction]

    init(
        id: String = UUID().uuidString,
        kind: ComputerUseBrowserNativeMessageKind,
        tabID: Int? = nil,
        windowID: Int? = nil,
        groupID: Int? = nil,
        url: String? = nil,
        host: String? = nil,
        fullAccess: Bool = false,
        allowed: Bool? = nil,
        reason: String? = nil,
        tabs: [ComputerUseBrowserTabDescriptor] = [],
        actions: [ComputerUseAgentAction] = []
    ) {
        self.id = id
        self.kind = kind
        self.tabID = tabID
        self.windowID = windowID
        self.groupID = groupID
        self.url = url
        self.host = host
        self.fullAccess = fullAccess
        self.allowed = allowed
        self.reason = reason
        self.tabs = tabs
        self.actions = actions
    }

    func dictionaryValue() -> [String: Any] {
        var result: [String: Any] = [
            "id": id,
            "type": kind.rawValue,
            "full_access": fullAccess
        ]
        if let tabID {
            result["tab_id"] = tabID
        }
        if let windowID {
            result["window_id"] = windowID
        }
        if let groupID {
            result["group_id"] = groupID
        }
        if let url {
            result["url"] = url
        }
        if let host {
            result["host"] = host
        }
        if let allowed {
            result["allowed"] = allowed
        }
        if let reason {
            result["reason"] = reason
        }
        if !tabs.isEmpty {
            result["tabs"] = tabs.map { $0.dictionaryValue() }
        }
        if !actions.isEmpty {
            result["actions"] = actions.map { $0.dictionaryValue() }
        }
        return result
    }
}

enum ComputerUseBrowserNativeMessageFramer {
    static func frame(_ payload: [String: Any]) throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: payload)
        var length = UInt32(body.count).littleEndian
        var framed = Data(bytes: &length, count: MemoryLayout<UInt32>.size)
        framed.append(body)
        return framed
    }

    static func unframe(_ data: Data) throws -> [String: Any] {
        guard data.count >= 4 else {
            throw ComputerUseBrowserNativeMessageFramingError.missingLength
        }

        let lengthBytes = Array(data.prefix(4))
        let length = UInt32(lengthBytes[0])
            | UInt32(lengthBytes[1]) << 8
            | UInt32(lengthBytes[2]) << 16
            | UInt32(lengthBytes[3]) << 24
        let expectedLength = Int(length)
        guard data.count - 4 >= expectedLength else {
            throw ComputerUseBrowserNativeMessageFramingError.incompletePayload
        }

        let body = data.dropFirst(4).prefix(expectedLength)
        guard let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw ComputerUseBrowserNativeMessageFramingError.invalidPayload
        }
        return object
    }
}

enum ComputerUseBrowserNativeMessageFramingError: LocalizedError, Equatable {
    case missingLength
    case incompletePayload
    case invalidPayload

    var errorDescription: String? {
        switch self {
        case .missingLength:
            "Native messaging frame is missing its length prefix."
        case .incompletePayload:
            "Native messaging frame ended before the advertised payload length."
        case .invalidPayload:
            "Native messaging frame did not contain a JSON object."
        }
    }
}

struct BrowserDOMSnapshot: Equatable {
    let page: ComputerUseWebPage
    let nodes: [BrowserDOMNodeSnapshot]
    let visibleText: [String]
    let pageContent: ComputerUseWebPageContent?

    init(
        page: ComputerUseWebPage,
        nodes: [BrowserDOMNodeSnapshot],
        visibleText: [String] = [],
        pageContent: ComputerUseWebPageContent? = nil
    ) {
        self.page = page
        self.nodes = nodes
        self.visibleText = visibleText
        self.pageContent = pageContent
    }
}

struct BrowserDOMNodeSnapshot: Equatable {
    var stableKey: String
    var role: String
    var tag: String
    var type: String
    var ariaLabel: String
    var labelText: String
    var placeholder: String
    var title: String
    var alt: String
    var text: String
    var value: String
    var rect: ComputerUseWebRect?
    var cssVisibility: String
    var cssDisplay: String
    var cssPointerEvents: String
    var isFocused: Bool
    var isChecked: Bool
    var isSelected: Bool
    var isDisabled: Bool
    var isReadOnly: Bool
    var isRequired: Bool
    var domPath: String
    var iframePath: String
    var shadowPath: String
    var nearbyText: [String]
    var formContext: [String]

    init(
        stableKey: String = "",
        role: String = "",
        tag: String = "",
        type: String = "",
        ariaLabel: String = "",
        labelText: String = "",
        placeholder: String = "",
        title: String = "",
        alt: String = "",
        text: String = "",
        value: String = "",
        rect: ComputerUseWebRect? = nil,
        cssVisibility: String = "visible",
        cssDisplay: String = "block",
        cssPointerEvents: String = "auto",
        isFocused: Bool = false,
        isChecked: Bool = false,
        isSelected: Bool = false,
        isDisabled: Bool = false,
        isReadOnly: Bool = false,
        isRequired: Bool = false,
        domPath: String = "",
        iframePath: String = "",
        shadowPath: String = "",
        nearbyText: [String] = [],
        formContext: [String] = []
    ) {
        self.stableKey = stableKey
        self.role = role
        self.tag = tag
        self.type = type
        self.ariaLabel = ariaLabel
        self.labelText = labelText
        self.placeholder = placeholder
        self.title = title
        self.alt = alt
        self.text = text
        self.value = value
        self.rect = rect
        self.cssVisibility = cssVisibility
        self.cssDisplay = cssDisplay
        self.cssPointerEvents = cssPointerEvents
        self.isFocused = isFocused
        self.isChecked = isChecked
        self.isSelected = isSelected
        self.isDisabled = isDisabled
        self.isReadOnly = isReadOnly
        self.isRequired = isRequired
        self.domPath = domPath
        self.iframePath = iframePath
        self.shadowPath = shadowPath
        self.nearbyText = nearbyText
        self.formContext = formContext
    }
}

enum BrowserDOMSnapshotNormalizer {
    static func normalize(
        _ snapshot: BrowserDOMSnapshot,
        idRegistry: ComputerUseElementIDRegistry,
        hostPolicy: ComputerUseBrowserHostPolicy = ComputerUseBrowserHostPolicy(),
        fullAccess: Bool = false
    ) -> ComputerUseWebSemanticObservation {
        let status = hostPolicy.status(for: snapshot.page.parsedURL, fullAccess: fullAccess)
        let identities = snapshot.nodes.map { identity(for: $0, pageURL: snapshot.page.url) }
        var identityCounts: [String: Int] = [:]
        identities.forEach { identityCounts[$0.baseFingerprint, default: 0] += 1 }

        var identityOccurrences: [String: Int] = [:]
        let normalizedNodes = zip(snapshot.nodes, identities).map { node, identity in
            let occurrence = identityOccurrences[identity.baseFingerprint, default: 0]
            identityOccurrences[identity.baseFingerprint] = occurrence + 1
            return normalizedNode(
                node,
                idRegistry: idRegistry,
                status: status,
                identity: identity,
                occurrence: occurrence,
                duplicateCount: identityCounts[identity.baseFingerprint] ?? 0
            )
        }

        return ComputerUseWebSemanticObservation(
            status: status,
            page: snapshot.page,
            activeElementID: normalizedNodes.first(where: \.isFocused)?.id,
            nodes: normalizedNodes,
            visibleText: compactVisibleText(from: snapshot, nodes: normalizedNodes),
            pageContent: snapshot.pageContent?.isEmpty == true ? nil : snapshot.pageContent
        )
    }

    static func accessibleName(for node: BrowserDOMNodeSnapshot) -> String {
        [
            node.ariaLabel,
            node.labelText,
            node.placeholder,
            node.title,
            node.alt,
            node.text,
            node.value
        ]
        .compactMap(cleanedText)
        .first ?? ""
    }

    private struct NodeIdentity {
        let stableKey: String
        let framePath: String
        let baseFingerprint: String
    }

    private static func identity(
        for node: BrowserDOMNodeSnapshot,
        pageURL: String
    ) -> NodeIdentity {
        let accessibleName = accessibleName(for: node)
        let stableKey = cleanedText(node.stableKey)
            ?? cleanedText(node.domPath)
            ?? "\(node.tag)|\(node.role)|\(accessibleName)"
        let framePath = cleanedText(node.iframePath) ?? ""
        let baseFingerprint = "web|\(pageURL)|\(framePath)|\(stableKey)"

        return NodeIdentity(
            stableKey: stableKey,
            framePath: framePath,
            baseFingerprint: baseFingerprint
        )
    }

    private static func normalizedNode(
        _ node: BrowserDOMNodeSnapshot,
        idRegistry: ComputerUseElementIDRegistry,
        status: ComputerUseBrowserAdapterStatus,
        identity: NodeIdentity,
        occurrence: Int,
        duplicateCount: Int
    ) -> ComputerUseWebSemanticNode {
        let accessibleName = accessibleName(for: node)
        let fingerprint = uniqueFingerprint(
            for: node,
            identity: identity,
            occurrence: occurrence,
            duplicateCount: duplicateCount
        )

        return ComputerUseWebSemanticNode(
            id: idRegistry.stableID(for: fingerprint),
            stableKey: identity.stableKey,
            role: cleanedText(node.role) ?? inferredRole(for: node),
            tag: cleanedText(node.tag)?.lowercased() ?? "",
            type: cleanedText(node.type)?.lowercased() ?? "",
            accessibleName: accessibleName,
            label: cleanedText(node.labelText) ?? "",
            placeholder: cleanedText(node.placeholder) ?? "",
            title: cleanedText(node.title) ?? "",
            alt: cleanedText(node.alt) ?? "",
            textPreview: truncated(cleanedText(node.text) ?? "", limit: 180),
            valuePreview: truncated(cleanedText(node.value) ?? "", limit: 180),
            rect: node.rect,
            cssVisibility: cleanedText(node.cssVisibility) ?? "",
            cssDisplay: cleanedText(node.cssDisplay) ?? "",
            cssPointerEvents: cleanedText(node.cssPointerEvents) ?? "",
            isFocused: node.isFocused,
            isChecked: node.isChecked,
            isSelected: node.isSelected,
            isDisabled: node.isDisabled,
            isReadOnly: node.isReadOnly,
            isRequired: node.isRequired,
            domPath: cleanedText(node.domPath) ?? "",
            iframePath: cleanedText(node.iframePath) ?? "",
            shadowPath: cleanedText(node.shadowPath) ?? "",
            nearbyText: compactStrings(node.nearbyText),
            formContext: compactStrings(node.formContext),
            actions: affordances(for: node, status: status)
        )
    }

    private static func uniqueFingerprint(
        for node: BrowserDOMNodeSnapshot,
        identity: NodeIdentity,
        occurrence: Int,
        duplicateCount: Int
    ) -> String {
        guard duplicateCount > 1 else { return identity.baseFingerprint }

        let pathDiscriminator = cleanedText(node.domPath).map { "dom:\($0)" }
        let shadowDiscriminator = cleanedText(node.shadowPath).map { "shadow:\($0)" }
        let discriminators = [pathDiscriminator, shadowDiscriminator].compactMap { $0 }
        guard !discriminators.isEmpty else {
            return "\(identity.baseFingerprint)|occurrence:\(occurrence)"
        }
        return "\(identity.baseFingerprint)|\(discriminators.joined(separator: "|"))"
    }

    private static func affordances(
        for node: BrowserDOMNodeSnapshot,
        status: ComputerUseBrowserAdapterStatus
    ) -> [ComputerUseWebActionAffordance] {
        guard status == .connected,
              !node.isDisabled,
              node.cssDisplay.lowercased() != "none",
              node.cssVisibility.lowercased() != "hidden",
              node.cssPointerEvents.lowercased() != "none"
        else {
            return []
        }

        var actions: [ComputerUseWebActionAffordance] = []
        let tag = node.tag.lowercased()
        let role = node.role.lowercased()
        let type = node.type.lowercased()

        if ["button", "link", "menuitem", "option", "tab"].contains(role) || ["button", "a"].contains(tag) {
            actions.append(contentsOf: [.click, .focus])
        }
        if tag == "select" || role == "combobox" || role == "listbox" {
            actions.append(contentsOf: [.focus, .select, .pressKey])
        }
        if tag == "textarea" || tag == "input" || role == "textbox" || role == "searchbox" {
            actions.append(.focus)
            if !node.isReadOnly {
                actions.append(contentsOf: [.type, .setValue, .pressKey])
            }
        }
        if type == "checkbox" || role == "checkbox" {
            actions.append(contentsOf: [.click, .check, .uncheck, .toggle])
        }
        if type == "radio" || role == "radio" {
            actions.append(contentsOf: [.click, .focus])
        }

        return Array(NSOrderedSet(array: actions).compactMap { $0 as? ComputerUseWebActionAffordance })
    }

    private static func inferredRole(for node: BrowserDOMNodeSnapshot) -> String {
        let tag = node.tag.lowercased()
        let type = node.type.lowercased()
        if tag == "input" {
            switch type {
            case "checkbox":
                return "checkbox"
            case "radio":
                return "radio"
            case "search":
                return "searchbox"
            default:
                return "textbox"
            }
        }
        if tag == "button" { return "button" }
        if tag == "a" { return "link" }
        if tag == "select" { return "combobox" }
        return tag
    }

    private static func compactVisibleText(
        from snapshot: BrowserDOMSnapshot,
        nodes: [ComputerUseWebSemanticNode]
    ) -> [String] {
        let nodeText = nodes.flatMap { node in
            [
                node.accessibleName,
                node.textPreview,
                node.valuePreview
            ]
        }
        let pageContentText = [
            snapshot.pageContent?.title
        ].compactMap { $0 }
        return Array(compactStrings(snapshot.visibleText + nodeText + pageContentText).prefix(80))
    }

    private static func compactStrings(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.compactMap { value in
            guard let cleaned = cleanedText(value),
                  !seen.contains(cleaned)
            else {
                return nil
            }
            seen.insert(cleaned)
            return truncated(cleaned, limit: 180)
        }
    }

    private static func cleanedText(_ value: String) -> String? {
        let cleaned = value
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func truncated(_ value: String, limit: Int) -> String {
        guard value.count > limit else { return value }
        return String(value.prefix(limit))
    }
}

enum ComputerUseBackendSelector {
    static func preferredBackend(for observation: ComputerUseObservation) -> ComputerUseSemanticBackend {
        if observation.webSemantics?.status == .connected {
            return .chromeDOM
        }
        if !observation.controls.isEmpty || !observation.nodes.isEmpty {
            return .accessibility
        }
        return .screenshotFallback
    }
}

enum ComputerUseBrowserActionRouter {
    static func usesBrowser(
        _ action: ComputerUseAgentAction,
        webTargetIDs: Set<Int>
    ) -> Bool {
        if action.normalizedAction == "navigate" {
            return true
        }
        if action.elementID > 0 {
            return webTargetIDs.contains(action.elementID)
        }
        switch action.normalizedAction {
        case "press_key", "scroll", "wait", "observe", "screenshot":
            return true
        default:
            return false
        }
    }

    static func usesBrowser(
        _ actions: [ComputerUseAgentAction],
        webObservation: ComputerUseWebSemanticObservation
    ) -> Bool {
        guard webObservation.status == .connected else {
            return false
        }
        if webObservation.nodes.isEmpty {
            return actions.contains { usesBrowser($0, webTargetIDs: []) }
        }

        let webTargetIDs = Set(webObservation.nodes.map(\.id))
        return actions.contains { usesBrowser($0, webTargetIDs: webTargetIDs) }
    }
}

enum ComputerUseBrowserNavigationRewriter {
    static func rewrite(
        _ actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation
    ) -> [ComputerUseAgentAction] {
        guard ComputerUseBackendSelector.preferredBackend(for: observation) == .chromeDOM else {
            return actions
        }

        var rewritten: [ComputerUseAgentAction] = []
        var index = 0
        while index < actions.count {
            if let match = navigationSequence(in: actions, startingAt: index, observation: observation) {
                rewritten.append(match.action)
                index = match.nextIndex
            } else {
                rewritten.append(actions[index])
                index += 1
            }
        }
        return rewritten
    }

    private static func navigationSequence(
        in actions: [ComputerUseAgentAction],
        startingAt startIndex: Int,
        observation: ComputerUseObservation
    ) -> (action: ComputerUseAgentAction, nextIndex: Int)? {
        guard startIndex < actions.count else { return nil }

        var index = startIndex
        if actions[index].normalizedAction == "focus",
           isAddressBar(actions[index], observation: observation) {
            index += 1
        }

        guard index < actions.count,
              ["type", "set_value"].contains(actions[index].normalizedAction),
              isAddressBar(actions[index], observation: observation),
              let url = navigationURL(from: actions[index].primaryText)
        else {
            return nil
        }

        let urlAction = actions[index]
        let nextIndex = index + 1
        guard nextIndex < actions.count,
              actions[nextIndex].normalizedAction == "press_key",
              actions[nextIndex].key == "return",
              isAddressBar(actions[nextIndex], observation: observation)
        else {
            return nil
        }

        return (
            ComputerUseAgentAction(
                action: "navigate",
                label: "Chrome tab",
                text: url.absoluteString,
                seconds: urlAction.seconds
            ),
            nextIndex + 1
        )
    }

    private static func isAddressBar(
        _ action: ComputerUseAgentAction,
        observation: ComputerUseObservation
    ) -> Bool {
        if action.label.localizedCaseInsensitiveContains("address and search bar") {
            return true
        }
        guard action.elementID != 0 else { return false }
        return observation.controls.contains { control in
            control.id == action.elementID &&
                control.label.localizedCaseInsensitiveContains("address and search bar")
        }
    }

    private static func navigationURL(from value: String) -> URL? {
        let trimmed = value
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
        else {
            return nil
        }

        let raw = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host(percentEncoded: false)?.isEmpty == false
        else {
            return nil
        }
        return url
    }
}

private extension String {
    var nilIfBlank: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
