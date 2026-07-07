import CoreGraphics
import Foundation
import OSLog

private let computerUseAgentLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "ComputerUseAgent"
)

@MainActor
protocol ComputerUseObserving: AnyObject {
    func captureComputerUseObservation(
        idRegistry: ComputerUseElementIDRegistry,
        previousActionResult: ComputerUseActionExecutionBatch?
    ) async -> ComputerUseObservation

    /// Waits until the UI stops mutating (or `maxWait` elapses) before the
    /// next observation. Backends with a real settle signal override this;
    /// the default is a short fixed pause.
    func waitForComputerUseUIToSettle(maxWait: TimeInterval) async
}

extension ComputerUseObserving {
    func waitForComputerUseUIToSettle(maxWait: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(min(maxWait, 0.3) * 1_000_000_000))
    }
}

@MainActor
protocol ComputerUseActionExecuting: AnyObject {
    func executeComputerUseActions(
        _ actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation
    ) async -> ComputerUseActionExecutionBatch
}

@MainActor
protocol ComputerUseAgentProvider {
    func nextStep(for request: ComputerUseAgentProviderRequest) async throws -> ComputerUseAgentDecision
    func finalizeResult(for request: ComputerUseResultFinalizationRequest) async throws -> ResultDisplaySpec?
}

extension ComputerUseAgentProvider {
    func finalizeResult(for request: ComputerUseResultFinalizationRequest) async throws -> ResultDisplaySpec? {
        nil
    }
}

struct GenericJSONComputerUseAgentProvider: ComputerUseAgentProvider {
    let settings: LLMSettings
    let codexConfig: CodexProxyConfig

    func nextStep(for request: ComputerUseAgentProviderRequest) async throws -> ComputerUseAgentDecision {
        try await LLMService(settings: settings, codexConfig: codexConfig)
            .nextComputerUseAgentDecision(request)
    }

    func finalizeResult(for request: ComputerUseResultFinalizationRequest) async throws -> ResultDisplaySpec? {
        try await LLMService(settings: settings, codexConfig: codexConfig)
            .finalizeComputerUseResult(request)
    }
}

/// Inputs for the post-done display finalization call. Action turns no longer
/// carry the display_spec grammar; rich result rendering happens here instead.
struct ComputerUseResultFinalizationRequest: Equatable {
    let goal: String
    let summary: String
    let resultKind: ResultKind
    let resultTitle: String
    let resultItems: [ResultItem]
    let appName: String
    let pageTitle: String
    let pageText: String
    let visibleText: [String]

    init(
        goal: String,
        summary: String,
        resultKind: ResultKind,
        resultTitle: String,
        resultItems: [ResultItem],
        appName: String,
        observation: ComputerUseObservation?
    ) {
        self.goal = goal
        self.summary = summary
        self.resultKind = resultKind
        self.resultTitle = resultTitle
        self.resultItems = resultItems
        self.appName = appName
        self.pageTitle = observation?.webSemantics?.pageContent?.title
            ?? observation?.webSemantics?.page.title
            ?? ""
        self.pageText = String((observation?.webSemantics?.pageContent?.text ?? "").prefix(6000))
        self.visibleText = Array(
            ((observation?.webSemantics?.visibleText).flatMap { $0.isEmpty ? nil : $0 }
                ?? observation?.visibleText
                ?? []).prefix(40)
        )
    }
}

struct ComputerUseAgentInput: Equatable {
    let rawTranscript: String
    let commandWord: String
    let appContext: AppContext?
    let goalState: ComputerUseGoalState
    let routinePrior: String?

    init(
        rawTranscript: String,
        commandWord: String,
        appContext: AppContext?,
        goalState: ComputerUseGoalState? = nil,
        routinePrior: String? = nil
    ) {
        self.rawTranscript = rawTranscript
        self.commandWord = commandWord
        self.appContext = appContext
        self.goalState = goalState ?? ComputerUseGoalState(rawTranscript: rawTranscript)
        self.routinePrior = routinePrior?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
    }
}

struct ComputerUseLoopConfiguration: Equatable {
    var maxTurns: Int = 12
    var maxActionCount: Int = 48
    var timeoutSeconds: TimeInterval = 240
    var allowsHighRiskActionsWithoutApproval = false
    var allowsDynamicTurnExtension = true

    /// Turn ceiling when the loop keeps making observable progress. Progressing
    /// turns extend the soft `maxTurns` budget one turn at a time up to this cap.
    var hardMaxTurns: Int {
        allowsDynamicTurnExtension ? maxTurns * 2 : maxTurns
    }

    static let `default` = ComputerUseLoopConfiguration()

    static func agentRun(fullAccess: Bool) -> ComputerUseLoopConfiguration {
        ComputerUseLoopConfiguration(
            maxTurns: fullAccess ? 20 : 16,
            maxActionCount: fullAccess ? 90 : 64,
            timeoutSeconds: fullAccess ? 480 : 360,
            allowsHighRiskActionsWithoutApproval: fullAccess
        )
    }
}

/// Relative reasoning-effort hint for one provider turn. Clients map this onto
/// their configured effort/thinking level: `routine` steps down one level,
/// `elevated` steps up one level.
enum ComputerUseTurnEffort: String, Equatable {
    case routine
    case standard
    case elevated
}

enum ComputerUseLoopEvent: Equatable {
    case observing(turn: Int, adapter: ComputerUseAdapterIndicator?)
    case planning(turn: Int, adapter: ComputerUseAdapterIndicator?)
    case acting(turn: Int, actions: [ComputerUseAgentAction], adapter: ComputerUseAdapterIndicator?)
    case stabilizing(turn: Int, adapter: ComputerUseAdapterIndicator?)
    case awaitingApproval(turn: Int, preview: String, adapter: ComputerUseAdapterIndicator?)
}

enum ComputerUseLoopOutcome: Equatable {
    case done
    case approvalRequired
    case browserHostApprovalRequired
    case askUser
    case failed
    case blocked
    case maxTurnsReached
    case cancelled
}

struct ComputerUseLoopResult {
    let outcome: ComputerUseLoopOutcome
    let summary: String
    let question: String?
    let failureReason: String?
    let resultPresentation: ResultPresentation?
    let approval: PendingComputerUseAgentApproval?
    let browserHostApproval: PendingComputerUseBrowserHostApproval?
    let routineTrace: [String]
    let turnCount: Int

    init(
        outcome: ComputerUseLoopOutcome,
        summary: String,
        question: String?,
        failureReason: String?,
        resultPresentation: ResultPresentation?,
        approval: PendingComputerUseAgentApproval?,
        browserHostApproval: PendingComputerUseBrowserHostApproval?,
        routineTrace: [String] = [],
        turnCount: Int = 0
    ) {
        self.outcome = outcome
        self.summary = summary
        self.question = question
        self.failureReason = failureReason
        self.resultPresentation = resultPresentation
        self.approval = approval
        self.browserHostApproval = browserHostApproval
        self.routineTrace = routineTrace
        self.turnCount = turnCount
    }

    static func done(
        _ summary: String,
        resultPresentation: ResultPresentation? = nil,
        routineTrace: [String] = [],
        turnCount: Int = 0
    ) -> ComputerUseLoopResult {
        ComputerUseLoopResult(
            outcome: .done,
            summary: summary.nilIfBlank ?? "Action complete",
            question: nil,
            failureReason: nil,
            resultPresentation: resultPresentation,
            approval: nil,
            browserHostApproval: nil,
            routineTrace: routineTrace,
            turnCount: turnCount
        )
    }

    static func approvalRequired(_ approval: PendingComputerUseAgentApproval) -> ComputerUseLoopResult {
        ComputerUseLoopResult(
            outcome: .approvalRequired,
            summary: approval.preview,
            question: nil,
            failureReason: nil,
            resultPresentation: nil,
            approval: approval,
            browserHostApproval: nil
        )
    }

    static func browserHostApprovalRequired(_ approval: PendingComputerUseBrowserHostApproval) -> ComputerUseLoopResult {
        ComputerUseLoopResult(
            outcome: .browserHostApprovalRequired,
            summary: approval.preview,
            question: nil,
            failureReason: nil,
            resultPresentation: nil,
            approval: nil,
            browserHostApproval: approval
        )
    }

    static func askUser(_ question: String) -> ComputerUseLoopResult {
        ComputerUseLoopResult(
            outcome: .askUser,
            summary: question.nilIfBlank ?? "More information is needed.",
            question: question.nilIfBlank ?? "More information is needed.",
            failureReason: nil,
            resultPresentation: nil,
            approval: nil,
            browserHostApproval: nil
        )
    }

    static func failed(_ reason: String) -> ComputerUseLoopResult {
        ComputerUseLoopResult(
            outcome: .failed,
            summary: reason.nilIfBlank ?? "Could not complete app action.",
            question: nil,
            failureReason: reason.nilIfBlank ?? "Could not complete app action.",
            resultPresentation: nil,
            approval: nil,
            browserHostApproval: nil
        )
    }

    static func blocked(_ reason: String, outcome: ComputerUseLoopOutcome = .blocked) -> ComputerUseLoopResult {
        ComputerUseLoopResult(
            outcome: outcome,
            summary: reason.nilIfBlank ?? "Computer use was blocked.",
            question: nil,
            failureReason: reason.nilIfBlank ?? "Computer use was blocked.",
            resultPresentation: nil,
            approval: nil,
            browserHostApproval: nil
        )
    }
}

final class ComputerUseElementIDRegistry {
    private var nextID = 1
    private var idsByFingerprint: [String: Int] = [:]

    func stableID(for fingerprint: String) -> Int {
        let cleaned = fingerprint.nilIfBlank ?? "element-\(nextID)"
        if let existing = idsByFingerprint[cleaned] {
            return existing
        }

        let id = nextID
        nextID += 1
        idsByFingerprint[cleaned] = id
        return id
    }
}

struct ComputerUsePoint: Equatable, Codable {
    var x: Double
    var y: Double
}

struct ComputerUseAgentAction: Equatable, Codable {
    var action: String
    var elementID: Int
    var label: String
    var text: String
    var value: String
    var key: String
    var direction: String
    var x: Double
    var y: Double
    var dx: Double
    var dy: Double
    var seconds: Double
    var path: [ComputerUsePoint]

    enum CodingKeys: String, CodingKey {
        case action
        case elementID = "element_id"
        case label
        case text
        case value
        case key
        case direction
        case x
        case y
        case dx
        case dy
        case seconds
        case path
    }

    init(
        action: String,
        elementID: Int = 0,
        label: String = "",
        text: String = "",
        value: String = "",
        key: String = "",
        direction: String = "",
        x: Double = 0,
        y: Double = 0,
        dx: Double = 0,
        dy: Double = 0,
        seconds: Double = 0,
        path: [ComputerUsePoint] = []
    ) {
        self.action = action
        self.elementID = elementID
        self.label = label
        self.text = text
        self.value = value
        self.key = key
        self.direction = direction
        self.x = x
        self.y = y
        self.dx = dx
        self.dy = dy
        self.seconds = seconds
        self.path = path
    }

    var normalizedAction: String {
        Self.normalizedActionName(action)
    }

    var primaryText: String {
        text.nilIfBlank ?? value
    }

    var hasCoordinates: Bool {
        x != 0 || y != 0
    }

    var previewLine: String {
        switch normalizedAction {
        case "click":
            return "Click \(targetPreview)"
        case "double_click":
            return "Double-click \(targetPreview)"
        case "focus":
            return "Focus \(targetPreview)"
        case "type":
            return "Type into \(targetPreview)"
        case "set_value":
            return "Set \(targetPreview)"
        case "navigate":
            return "Navigate to \(primaryText.nilIfBlank ?? targetPreview)"
        case "select":
            let selected = primaryText.nilIfBlank
            return selected.map { "Select \($0) in \(targetPreview)" } ?? "Select \(targetPreview)"
        case "press_key":
            return "Press \(key.nilIfBlank ?? "key")"
        case "scroll":
            return "Scroll \(direction.nilIfBlank ?? deltaPreview ?? "view")"
        case "wait":
            return "Wait"
        case "drag":
            return "Drag"
        case "screenshot", "observe":
            return "Observe"
        default:
            return targetPreview
        }
    }

    func normalized() -> ComputerUseAgentAction? {
        let normalizedName = normalizedAction
        guard Self.allowedActions.contains(normalizedName) else { return nil }

        var copy = self
        copy.action = normalizedName
        copy.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.key = Self.normalizedKeyName(key)
        copy.direction = Self.normalizedDirectionName(direction)
        copy.seconds = max(0, min(seconds, 10))
        return copy
    }

    /// Maps provider coordinates from screenshot pixel space into screen points.
    func scalingCoordinates(dividedBy scale: Double) -> ComputerUseAgentAction {
        guard scale > 0, scale != 1 else { return self }
        var copy = self
        copy.x = x / scale
        copy.y = y / scale
        copy.dx = dx / scale
        copy.dy = dy / scale
        copy.path = path.map { ComputerUsePoint(x: $0.x / scale, y: $0.y / scale) }
        return copy
    }

    func dictionaryValue() -> [String: Any] {
        [
            "action": action,
            "element_id": elementID,
            "label": label,
            "text": text,
            "value": value,
            "key": key,
            "direction": direction,
            "x": x,
            "y": y,
            "dx": dx,
            "dy": dy,
            "seconds": seconds,
            "path": path.map { ["x": $0.x, "y": $0.y] }
        ]
    }

    static func fromJSON(_ object: [String: Any]) -> ComputerUseAgentAction? {
        let actionName = (object["action"] as? String)
            ?? (object["type"] as? String)
            ?? ""
        let pathObjects = object["path"] as? [[String: Any]] ?? []
        let points = pathObjects.map {
            ComputerUsePoint(
                x: Self.doubleValue($0["x"]),
                y: Self.doubleValue($0["y"])
            )
        }

        let action = ComputerUseAgentAction(
            action: actionName,
            elementID: Self.intValue(object["element_id"] ?? object["control_id"]),
            label: (object["label"] as? String) ?? "",
            text: (object["text"] as? String) ?? "",
            value: (object["value"] as? String) ?? "",
            key: (object["key"] as? String) ?? "",
            direction: (object["direction"] as? String) ?? "",
            x: Self.doubleValue(object["x"]),
            y: Self.doubleValue(object["y"]),
            dx: Self.doubleValue(object["dx"]),
            dy: Self.doubleValue(object["dy"]),
            seconds: Self.doubleValue(object["seconds"]),
            path: points
        )
        return action.normalized()
    }

    static let allowedActions: Set<String> = [
        "click",
        "double_click",
        "focus",
        "type",
        "set_value",
        "navigate",
        "select",
        "press_key",
        "scroll",
        "wait",
        "drag",
        "screenshot",
        "observe"
    ]

    static func normalizedActionName(_ value: String) -> String {
        let cleaned = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")

        switch cleaned {
        case "doubleclick", "double_click", "double_tap":
            return "double_click"
        case "setvalue", "set_value", "set_text", "fill":
            return "set_value"
        case "keypress", "key_press", "press", "presskey", "press_key":
            return "press_key"
        case "screenshot", "screen_shot":
            return "screenshot"
        default:
            return cleaned
        }
    }

    static func normalizedKeyName(_ value: String) -> String {
        let cleaned = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")

        switch cleaned {
        case "enter":
            return "return"
        case "esc":
            return "escape"
        case "backspace":
            return "delete"
        case "arrow_up":
            return "up"
        case "arrow_down":
            return "down"
        case "arrow_left":
            return "left"
        case "arrow_right":
            return "right"
        default:
            return cleaned
        }
    }

    static func normalizedDirectionName(_ value: String) -> String {
        let cleaned = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch cleaned {
        case "north":
            return "up"
        case "south":
            return "down"
        case "west":
            return "left"
        case "east":
            return "right"
        default:
            return cleaned
        }
    }

    private var targetPreview: String {
        if let label = label.nilIfBlank {
            return label
        }
        if elementID > 0 {
            return "element \(elementID)"
        }
        if hasCoordinates {
            return "point \(Int(x)), \(Int(y))"
        }
        return "target"
    }

    private var deltaPreview: String? {
        guard dx != 0 || dy != 0 else { return nil }
        return "\(Int(dx)), \(Int(dy))"
    }

    private static func intValue(_ value: Any?) -> Int {
        if let int = value as? Int {
            return int
        }
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let string = value as? String {
            return Int(string) ?? 0
        }
        return 0
    }

    private static func doubleValue(_ value: Any?) -> Double {
        if let double = value as? Double {
            return double
        }
        if let int = value as? Int {
            return Double(int)
        }
        if let number = value as? NSNumber {
            return number.doubleValue
        }
        if let string = value as? String {
            return Double(string) ?? 0
        }
        return 0
    }
}

enum ComputerUseAgentDecisionKind: String, Codable, Equatable, CaseIterable {
    case actions
    case askUser = "ask_user"
    case done
    case failed
}

struct ComputerUseAgentDecision: Equatable {
    let kind: ComputerUseAgentDecisionKind
    let actions: [ComputerUseAgentAction]
    let summary: String
    let question: String
    let reason: String
    var resultKind: ResultKind = .none
    var resultTitle: String = ""
    var resultItems: [ResultItem] = []
    var displaySpec: ResultDisplaySpec?
    /// Provider response id (OpenAI Responses) used to chain reasoning state
    /// into the next turn. Nil for providers without response chaining.
    var providerResponseID: String?

    static func decodeJSON(_ text: String) throws -> ComputerUseAgentDecision {
        let data = Data(text.utf8)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ComputerUseAgentDecisionDecodingError.invalidJSON
        }

        let rawStatus = (object["status"] as? String)
            ?? (object["state"] as? String)
            ?? (object["type"] as? String)
            ?? (object["decision"] as? String)
            ?? (object["action"] as? String)
            ?? ""
        let actions = ((object["actions"] as? [[String: Any]])
            ?? (object["steps"] as? [[String: Any]])
            ?? [])
            .compactMap(ComputerUseAgentAction.fromJSON)

        let kind: ComputerUseAgentDecisionKind
        switch rawStatus
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
        {
        case "actions", "act", "continue":
            kind = .actions
        case "ask_user", "ask", "question":
            kind = .askUser
        case "done", "complete", "completed", "success":
            kind = .done
        case "failed", "fail", "failure", "blocked":
            kind = .failed
        default:
            if !actions.isEmpty {
                kind = .actions
            } else {
                throw ComputerUseAgentDecisionDecodingError.missingStatus
            }
        }

        return ComputerUseAgentDecision(
            kind: kind,
            actions: actions,
            summary: ((object["summary"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines),
            question: ((object["question"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines),
            reason: ((object["reason"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines),
            resultKind: ResultKind(
                rawValue: ((object["result_kind"] as? String) ?? "none")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
            ) ?? .none,
            resultTitle: ((object["result_title"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines),
            resultItems: ((object["result_items"] as? [[String: Any]]) ?? [])
                .compactMap(ResultItem.fromJSON),
            displaySpec: (object["display_spec"] as? [String: Any])
                .flatMap(ResultDisplaySpec.fromJSON)
        )
    }
}

enum ComputerUseAgentDecisionDecodingError: LocalizedError {
    case invalidJSON
    case missingStatus

    var errorDescription: String? {
        switch self {
        case .invalidJSON:
            "The provider did not return valid computer-use JSON."
        case .missingStatus:
            "The provider did not return a computer-use status."
        }
    }
}

struct ComputerUseScreenshot: Equatable {
    let path: String?
    let mimeType: String
    let base64Data: String?
    let width: Int
    let height: Int
    /// Screenshot pixels per screen point. Coordinates returned by the provider
    /// are in screenshot pixel space and are divided by this before execution.
    var coordinateScale: Double = 1

    func dictionaryValue(includeData: Bool) -> [String: Any] {
        var result: [String: Any] = [
            "path": path ?? "",
            "mime_type": mimeType,
            "width": width,
            "height": height,
            "coordinate_space": "Click/drag coordinates must be given in this screenshot's pixel space."
        ]
        if includeData, let base64Data {
            result["base64_data"] = base64Data
        }
        return result
    }
}

struct ComputerUseAccessibilityNode: Equatable {
    let id: Int
    let parentID: Int?
    let depth: Int
    let role: String
    let label: String
    let title: String
    let placeholder: String
    let valuePreview: String?
    let frameDescription: String?
    let isFocused: Bool
    let isSelected: Bool
    let isHidden: Bool
    let isSettable: Bool
    let actions: [String]

    func dictionaryValue() -> [String: Any] {
        // Compact provider-facing serialization: empty and default-false fields
        // are omitted so large trees stay within the provider payload budget.
        var result: [String: Any] = [
            "id": id,
            "role": role
        ]
        if let parentID, parentID != 0 {
            result["parent_id"] = parentID
        }
        if depth != 0 {
            result["depth"] = depth
        }
        if let label = label.nilIfBlank {
            result["label"] = label
        }
        if let title = title.nilIfBlank, title != label {
            result["title"] = title
        }
        if let placeholder = placeholder.nilIfBlank {
            result["placeholder"] = placeholder
        }
        if let valuePreview = valuePreview?.nilIfBlank {
            result["value_preview"] = valuePreview
        }
        if let frameDescription = frameDescription?.nilIfBlank {
            result["frame"] = frameDescription
        }
        if isFocused {
            result["is_focused"] = true
        }
        if isSelected {
            result["is_selected"] = true
        }
        if isHidden {
            result["is_hidden"] = true
        }
        if isSettable {
            result["is_settable"] = true
        }
        if !actions.isEmpty {
            result["actions"] = actions
        }
        return result
    }
}

struct ComputerUseObservationDiff: Equatable {
    let focusChanged: Bool
    let appChanged: Bool
    let titleChanged: Bool
    let changedValueElementIDs: [Int]
    let modalAppeared: Bool
    let previousActionSummary: String

    static let empty = ComputerUseObservationDiff(
        focusChanged: false,
        appChanged: false,
        titleChanged: false,
        changedValueElementIDs: [],
        modalAppeared: false,
        previousActionSummary: ""
    )

    static func between(
        _ previous: ComputerUseObservation?,
        _ current: ComputerUseObservation,
        previousActionResult: ComputerUseActionExecutionBatch?
    ) -> ComputerUseObservationDiff {
        guard let previous else {
            return ComputerUseObservationDiff(
                focusChanged: false,
                appChanged: false,
                titleChanged: false,
                changedValueElementIDs: [],
                modalAppeared: current.nodes.contains { $0.role.lowercased().contains("dialog") },
                previousActionSummary: previousActionResult?.summary ?? ""
            )
        }

        let previousFocused = previous.focusedElementID
        let currentFocused = current.focusedElementID
        let previousValues = Dictionary(uniqueKeysWithValues: previous.nodes.map { ($0.id, $0.valuePreview ?? "") })
        let changedValues = current.nodes.compactMap { node -> Int? in
            guard let oldValue = previousValues[node.id],
                  oldValue != (node.valuePreview ?? "")
            else {
                return nil
            }
            return node.id
        }

        let previousHadModal = previous.nodes.contains { $0.role.lowercased().contains("dialog") || $0.role.lowercased().contains("sheet") }
        let currentHasModal = current.nodes.contains { $0.role.lowercased().contains("dialog") || $0.role.lowercased().contains("sheet") }

        return ComputerUseObservationDiff(
            focusChanged: previousFocused != currentFocused,
            appChanged: previous.bundleIdentifier != current.bundleIdentifier,
            titleChanged: previous.windowTitle != current.windowTitle,
            changedValueElementIDs: changedValues,
            modalAppeared: !previousHadModal && currentHasModal,
            previousActionSummary: previousActionResult?.summary ?? ""
        )
    }

    func dictionaryValue() -> [String: Any] {
        [
            "focus_changed": focusChanged,
            "app_changed": appChanged,
            "title_changed": titleChanged,
            "changed_value_element_ids": changedValueElementIDs,
            "modal_appeared": modalAppeared,
            "previous_action_summary": previousActionSummary
        ]
    }
}

struct ComputerUseObservation: Equatable {
    let turnIndex: Int
    let capturedAt: Date
    let appName: String?
    let bundleIdentifier: String?
    let windowTitle: String?
    let focusedElementID: Int?
    let controls: [ComputerUseControlDescriptor]
    let nodes: [ComputerUseAccessibilityNode]
    let visibleText: [String]
    let webSemantics: ComputerUseWebSemanticObservation?
    let screenshot: ComputerUseScreenshot?
    let diff: ComputerUseObservationDiff

    init(
        turnIndex: Int,
        capturedAt: Date,
        appName: String?,
        bundleIdentifier: String?,
        windowTitle: String?,
        focusedElementID: Int?,
        controls: [ComputerUseControlDescriptor],
        nodes: [ComputerUseAccessibilityNode],
        visibleText: [String],
        webSemantics: ComputerUseWebSemanticObservation? = nil,
        screenshot: ComputerUseScreenshot?,
        diff: ComputerUseObservationDiff
    ) {
        self.turnIndex = turnIndex
        self.capturedAt = capturedAt
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.windowTitle = windowTitle
        self.focusedElementID = focusedElementID
        self.controls = controls
        self.nodes = nodes
        self.visibleText = visibleText
        self.webSemantics = webSemantics
        self.screenshot = screenshot
        self.diff = diff
    }

    func with(turnIndex: Int, diff: ComputerUseObservationDiff) -> ComputerUseObservation {
        ComputerUseObservation(
            turnIndex: turnIndex,
            capturedAt: capturedAt,
            appName: appName,
            bundleIdentifier: bundleIdentifier,
            windowTitle: windowTitle,
            focusedElementID: focusedElementID,
            controls: controls,
            nodes: nodes,
            visibleText: visibleText,
            webSemantics: webSemantics,
            screenshot: screenshot,
            diff: diff
        )
    }

    func with(webSemantics: ComputerUseWebSemanticObservation?) -> ComputerUseObservation {
        ComputerUseObservation(
            turnIndex: turnIndex,
            capturedAt: capturedAt,
            appName: appName,
            bundleIdentifier: bundleIdentifier,
            windowTitle: windowTitle,
            focusedElementID: focusedElementID,
            controls: controls,
            nodes: nodes,
            visibleText: visibleText,
            webSemantics: webSemantics,
            screenshot: screenshot,
            diff: diff
        )
    }

    func dictionaryValue(includeScreenshotData: Bool) -> [String: Any] {
        // Top-level visible text that the web adapter already reports is
        // dropped so the same prose is not serialized twice per turn.
        let webVisibleText = Set((webSemantics?.visibleText ?? []).map { $0.lowercased() })
        let dedupedVisibleText = webVisibleText.isEmpty
            ? visibleText
            : visibleText.filter { !webVisibleText.contains($0.lowercased()) }

        return [
            "turn_index": turnIndex,
            "captured_at": ISO8601DateFormatter().string(from: capturedAt),
            "frontmost_app": [
                "name": appName ?? "",
                "bundle_identifier": bundleIdentifier ?? "",
                "window_title": windowTitle ?? ""
            ],
            "focused_element_id": focusedElementID ?? 0,
            "preferred_backend": ComputerUseBackendSelector.preferredBackend(for: self).rawValue,
            "controls": controls.map { control in
                var entry: [String: Any] = [
                    "id": control.id,
                    "label": control.label,
                    "role": control.role
                ]
                if let valuePreview = control.valuePreview?.nilIfBlank {
                    entry["value_preview"] = valuePreview
                }
                if let frame = control.frameDescription?.nilIfBlank {
                    entry["frame"] = frame
                }
                if !control.nearbyText.isEmpty {
                    entry["nearby_text"] = control.nearbyText
                }
                if control.isSettable {
                    entry["is_settable"] = true
                }
                if !control.actions.isEmpty {
                    entry["actions"] = control.actions
                }
                return entry
            },
            "accessibility_tree": nodes.map { $0.dictionaryValue() },
            "visible_text": dedupedVisibleText,
            "web_semantics": webSemantics?.dictionaryValue() ?? [:],
            "screenshot": screenshot?.dictionaryValue(includeData: includeScreenshotData) ?? [:],
            "diff": diff.dictionaryValue()
        ]
    }

    /// Progressively slimmer copy used when a provider turn fails on payload
    /// size or latency. Level 1 drops readable page content and halves node
    /// budgets; level 2 keeps only actionable web nodes and a minimal AX tree.
    func degraded(level: Int) -> ComputerUseObservation {
        guard level > 0 else { return self }
        let nodeBudget = level >= 2 ? 60 : 120
        let webNodeBudget = level >= 2 ? 40 : 100
        let textBudget = level >= 2 ? 20 : 40
        return ComputerUseObservation(
            turnIndex: turnIndex,
            capturedAt: capturedAt,
            appName: appName,
            bundleIdentifier: bundleIdentifier,
            windowTitle: windowTitle,
            focusedElementID: focusedElementID,
            controls: Array(controls.prefix(nodeBudget)),
            nodes: Array(nodes.prefix(nodeBudget)),
            visibleText: Array(visibleText.prefix(textBudget)),
            webSemantics: webSemantics?.degraded(
                maxNodes: webNodeBudget,
                includePageContent: false,
                actionableOnly: level >= 2
            ),
            screenshot: screenshot,
            diff: diff
        )
    }
}

struct ComputerUseAgentProviderRequest: Equatable {
    let goal: String
    let goalState: ComputerUseGoalState
    let commandWord: String
    let routinePrior: String?
    let turnIndex: Int
    let maxTurns: Int
    let appContext: AppContext?
    let observation: ComputerUseObservation
    let previousActionResult: ComputerUseActionExecutionBatch?
    /// Compact one-line summaries of earlier turns (plan → result), newest last.
    let turnHistory: [String]
    /// OpenAI Responses id of the previous turn so server-side reasoning state
    /// carries across the loop. Ignored by providers without response chaining.
    let previousResponseID: String?
    let effort: ComputerUseTurnEffort

    init(
        goal: String,
        goalState: ComputerUseGoalState? = nil,
        commandWord: String,
        routinePrior: String? = nil,
        turnIndex: Int,
        maxTurns: Int,
        appContext: AppContext?,
        observation: ComputerUseObservation,
        previousActionResult: ComputerUseActionExecutionBatch?,
        turnHistory: [String] = [],
        previousResponseID: String? = nil,
        effort: ComputerUseTurnEffort = .standard
    ) {
        self.goal = goal
        self.goalState = goalState ?? ComputerUseGoalState(rawTranscript: goal)
        self.commandWord = commandWord
        self.routinePrior = routinePrior?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
        self.turnIndex = turnIndex
        self.maxTurns = maxTurns
        self.appContext = appContext
        self.observation = observation
        self.previousActionResult = previousActionResult
        self.turnHistory = turnHistory.suffix(12).map { String($0.prefix(240)) }
        self.previousResponseID = previousResponseID?.nilIfBlank
        self.effort = effort
    }

    func dictionaryValue(includeScreenshotData: Bool) -> [String: Any] {
        [
            "goal": goal,
            "goal_state": goalState.dictionaryValue(observation: observation),
            "command_word": commandWord,
            "routine_prior": routinePrior ?? "",
            "turn_index": turnIndex,
            "max_turns": maxTurns,
            "previous_turns": turnHistory,
            "initial_app": [
                "name": appContext?.name ?? "",
                "bundle_identifier": appContext?.bundleIdentifier ?? ""
            ],
            "observation": observation.dictionaryValue(includeScreenshotData: includeScreenshotData),
            "previous_action_result": previousActionResult?.dictionaryValue() ?? [:]
        ]
    }

    /// Copy with a slimmer observation for retry attempts after provider
    /// timeouts or payload-size failures.
    func degraded(level: Int) -> ComputerUseAgentProviderRequest {
        ComputerUseAgentProviderRequest(
            goal: goal,
            goalState: goalState,
            commandWord: commandWord,
            routinePrior: routinePrior,
            turnIndex: turnIndex,
            maxTurns: maxTurns,
            appContext: appContext,
            observation: observation.degraded(level: level),
            previousActionResult: previousActionResult,
            turnHistory: turnHistory,
            previousResponseID: previousResponseID,
            effort: effort
        )
    }
}

struct ComputerUseActionExecutionResult: Equatable {
    let action: ComputerUseAgentAction
    let succeeded: Bool
    let message: String

    func dictionaryValue() -> [String: Any] {
        [
            "action": action.dictionaryValue(),
            "succeeded": succeeded,
            "message": message
        ]
    }
}

struct ComputerUseActionExecutionBatch: Equatable {
    let results: [ComputerUseActionExecutionResult]

    var attemptedActions: Int {
        results.count
    }

    var completedActions: Int {
        results.filter(\.succeeded).count
    }

    var failedAction: ComputerUseAgentAction? {
        results.first(where: { !$0.succeeded })?.action
    }

    var summary: String {
        if let failed = results.first(where: { !$0.succeeded }) {
            return "Failed: \(failed.action.previewLine)"
        }
        guard !results.isEmpty else { return "No actions executed" }
        return "Executed \(completedActions) action\(completedActions == 1 ? "" : "s")"
    }

    func dictionaryValue() -> [String: Any] {
        [
            "attempted_actions": attemptedActions,
            "completed_actions": completedActions,
            "failed_action": failedAction?.dictionaryValue() ?? [:],
            "summary": summary,
            "results": results.map { $0.dictionaryValue() }
        ]
    }
}

final class PendingComputerUseAgentApproval {
    fileprivate let state: ComputerUseLoopState
    let actions: [ComputerUseAgentAction]
    let observation: ComputerUseObservation
    let risk: IntentRisk

    var preview: String {
        actions.map(\.previewLine).joined(separator: "\n")
    }

    fileprivate init(
        state: ComputerUseLoopState,
        actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation,
        risk: IntentRisk
    ) {
        self.state = state
        self.actions = actions
        self.observation = observation
        self.risk = risk
    }
}

final class PendingComputerUseBrowserHostApproval {
    fileprivate let state: ComputerUseLoopState
    let host: String
    let observation: ComputerUseObservation

    var preview: String {
        "Allow Chrome DOM access for \(host)?"
    }

    fileprivate init(
        state: ComputerUseLoopState,
        host: String,
        observation: ComputerUseObservation
    ) {
        self.state = state
        self.host = host
        self.observation = observation
    }
}

fileprivate final class ComputerUseLoopState {
    let traceID = UUID().uuidString
    let input: ComputerUseAgentInput
    let configuration: ComputerUseLoopConfiguration
    let startedAt = Date()
    let idRegistry = ComputerUseElementIDRegistry()
    var turnIndex = 0
    var actionCount = 0
    var previousActionResult: ComputerUseActionExecutionBatch?
    var lastObservation: ComputerUseObservation?
    var staleChromeTargetRecoveries = 0
    var routineTrace: [String] = []
    var turnHistory: [String] = []
    var providerResponseID: String?
    var extraTurnsGranted = 0
    var lastActionSignature: String?
    var repeatedActionStreak = 0

    var effectiveMaxTurns: Int {
        min(configuration.hardMaxTurns, configuration.maxTurns + extraTurnsGranted)
    }

    func grantProgressTurnExtension() {
        guard configuration.allowsDynamicTurnExtension else { return }
        let ceiling = configuration.hardMaxTurns - configuration.maxTurns
        extraTurnsGranted = min(ceiling, extraTurnsGranted + 1)
    }

    init(input: ComputerUseAgentInput, configuration: ComputerUseLoopConfiguration) {
        self.input = input
        self.configuration = configuration
    }
}

@MainActor
final class ComputerUseAgentLoop {
    private let provider: any ComputerUseAgentProvider
    private weak var observer: (any ComputerUseObserving)?
    private weak var executor: (any ComputerUseActionExecuting)?
    private let configuration: ComputerUseLoopConfiguration

    init(
        provider: any ComputerUseAgentProvider,
        observer: any ComputerUseObserving,
        executor: any ComputerUseActionExecuting,
        configuration: ComputerUseLoopConfiguration = .default
    ) {
        self.provider = provider
        self.observer = observer
        self.executor = executor
        self.configuration = configuration
    }

    func start(
        input: ComputerUseAgentInput,
        eventHandler: (ComputerUseLoopEvent) -> Void
    ) async -> ComputerUseLoopResult {
        let state = ComputerUseLoopState(input: input, configuration: configuration)
        return await continueLoop(state: state, eventHandler: eventHandler)
    }

    func resumeAfterApproval(
        _ approval: PendingComputerUseAgentApproval,
        eventHandler: (ComputerUseLoopEvent) -> Void
    ) async -> ComputerUseLoopResult {
        let state = approval.state
        let executionResult = await execute(
            approval.actions,
            state: state,
            observation: approval.observation,
            eventHandler: eventHandler
        )
        if let terminal = executionResult {
            return terminal
        }
        state.turnHistory.append(Self.turnHistoryLine(
            turn: state.turnIndex,
            reason: "User approved high-risk actions",
            actions: approval.actions,
            result: state.previousActionResult
        ))
        if (state.previousActionResult?.completedActions ?? 0) > 0 {
            state.grantProgressTurnExtension()
        }
        state.turnIndex += 1
        return await continueLoop(state: state, eventHandler: eventHandler)
    }

    func resumeAfterBrowserHostApproval(
        _ approval: PendingComputerUseBrowserHostApproval,
        eventHandler: (ComputerUseLoopEvent) -> Void
    ) async -> ComputerUseLoopResult {
        await continueLoop(state: approval.state, eventHandler: eventHandler)
    }

    private func continueLoop(
        state: ComputerUseLoopState,
        eventHandler: (ComputerUseLoopEvent) -> Void
    ) async -> ComputerUseLoopResult {
        while true {
            if Task.isCancelled {
                return .blocked("Computer use was cancelled.", outcome: .cancelled)
            }

            if Date().timeIntervalSince(state.startedAt) > state.configuration.timeoutSeconds {
                return .blocked("Computer use timed out.")
            }

            guard state.turnIndex < state.effectiveMaxTurns else {
                return .blocked(
                    "Stopped after \(state.effectiveMaxTurns) turns.",
                    outcome: .maxTurnsReached
                )
            }

            guard let observer else {
                return .failed("Computer-use observation is unavailable.")
            }

            let previousAdapter = state.lastObservation.flatMap(Self.adapterIndicator)
            eventHandler(.observing(turn: state.turnIndex, adapter: previousAdapter))
            var observation = await observer.captureComputerUseObservation(
                idRegistry: state.idRegistry,
                previousActionResult: state.previousActionResult
            )
            let diff = ComputerUseObservationDiff.between(
                state.lastObservation,
                observation,
                previousActionResult: state.previousActionResult
            )
            observation = observation.with(turnIndex: state.turnIndex, diff: diff)
            state.lastObservation = observation
            let observationAdapter = Self.adapterIndicator(for: observation)
            if observationAdapter != previousAdapter {
                eventHandler(.observing(turn: state.turnIndex, adapter: observationAdapter))
            }

            ComputerUseTraceStore.writeTurn(
                traceID: state.traceID,
                turn: state.turnIndex,
                stage: "observation",
                payload: observation.dictionaryValue(includeScreenshotData: false)
            )

            if Self.isChromeApp(state.input.appContext?.bundleIdentifier),
               observation.webSemantics == nil {
                ComputerUseTraceStore.writeTurn(
                    traceID: state.traceID,
                    turn: state.turnIndex,
                    stage: "chrome_adapter_unavailable",
                    payload: [
                        "initial_bundle_identifier": state.input.appContext?.bundleIdentifier ?? "",
                        "observed_bundle_identifier": observation.bundleIdentifier ?? "",
                        "reason": "Chrome workflow has no Chrome DOM adapter observation; AX fallback is disabled."
                    ]
                )
                return .failed("Chrome adapter is unavailable; refusing AX fallback for Chrome workflow.")
            }

            if Self.isWhisperBubbleObservation(observation),
               ComputerUseBackendSelector.preferredBackend(for: observation) != .chromeDOM {
                ComputerUseTraceStore.writeTurn(
                    traceID: state.traceID,
                    turn: state.turnIndex,
                    stage: "self_control_blocked",
                    payload: [
                        "bundle_identifier": observation.bundleIdentifier ?? "",
                        "reason": "Computer-use agent is not allowed to control WhisperBubble itself."
                    ]
                )
                return .failed("Computer use cannot control WhisperBubble itself.")
            }

            if let suspiciousText = ComputerUseRiskPolicy.suspiciousInstruction(in: observation) {
                return .askUser(
                    "The active app is showing suspicious instructions: \(suspiciousText). Please confirm what to do next."
                )
            }
            if observation.webSemantics?.status == .hostApprovalRequired {
                let host = observation.webSemantics?.page.parsedURL?.host(percentEncoded: false) ?? "this website"
                let approval = PendingComputerUseBrowserHostApproval(
                    state: state,
                    host: host,
                    observation: observation
                )
                eventHandler(.awaitingApproval(
                    turn: state.turnIndex,
                    preview: approval.preview,
                    adapter: .chromeExtension
                ))
                return .browserHostApprovalRequired(approval)
            }

            let request = ComputerUseAgentProviderRequest(
                goal: state.input.rawTranscript,
                goalState: state.input.goalState,
                commandWord: state.input.commandWord,
                routinePrior: state.input.routinePrior,
                turnIndex: state.turnIndex,
                maxTurns: state.effectiveMaxTurns,
                appContext: state.input.appContext,
                observation: observation,
                previousActionResult: state.previousActionResult,
                turnHistory: state.turnHistory,
                // Re-anchor the response chain every six turns: an unbounded
                // previous_response_id chain re-carries every prior
                // observation and screenshot server-side, which made late
                // turns time out. turn_history preserves continuity across
                // the reset.
                previousResponseID: state.turnIndex % 6 == 0 ? nil : state.providerResponseID,
                effort: Self.turnEffort(state: state, diff: diff)
            )

            eventHandler(.planning(turn: state.turnIndex, adapter: observationAdapter))
            let decision: ComputerUseAgentDecision
            do {
                decision = try await requestDecisionWithRetry(request, state: state)
            } catch {
                ComputerUseTraceStore.writeTurn(
                    traceID: state.traceID,
                    turn: state.turnIndex,
                    stage: "provider_error",
                    payload: ["error": error.localizedDescription]
                )
                return .failed(error.localizedDescription)
            }
            state.providerResponseID = decision.providerResponseID ?? state.providerResponseID

            ComputerUseTraceStore.writeTurn(
                traceID: state.traceID,
                turn: state.turnIndex,
                stage: "provider_decision",
                payload: [
                    "kind": decision.kind.rawValue,
                    "summary": decision.summary,
                    "question": decision.question,
                    "reason": decision.reason,
                    "result_kind": decision.resultKind.rawValue,
                    "result_title": decision.resultTitle,
                    "result_items": decision.resultItems.map { $0.dictionaryValue() },
                    "display_spec": decision.displaySpec?.dictionaryValue() ?? [:],
                    "actions": decision.actions.map { $0.dictionaryValue() }
                ]
            )

            switch decision.kind {
            case .done:
                state.routineTrace.append("Done: \(decision.summary.nilIfBlank ?? "Action complete")")
                var displaySpec = decision.displaySpec
                if displaySpec == nil,
                   decision.resultKind == .answer || decision.resultKind == .artifact {
                    let finalization = ComputerUseResultFinalizationRequest(
                        goal: state.input.rawTranscript,
                        summary: decision.summary,
                        resultKind: decision.resultKind,
                        resultTitle: decision.resultTitle,
                        resultItems: decision.resultItems,
                        appName: observation.appName ?? state.input.appContext?.name ?? "",
                        observation: observation
                    )
                    do {
                        displaySpec = try await provider.finalizeResult(for: finalization)
                        ComputerUseTraceStore.writeTurn(
                            traceID: state.traceID,
                            turn: state.turnIndex,
                            stage: "result_finalization",
                            payload: ["produced_display_spec": displaySpec != nil]
                        )
                    } catch {
                        ComputerUseTraceStore.writeTurn(
                            traceID: state.traceID,
                            turn: state.turnIndex,
                            stage: "result_finalization",
                            payload: ["error": error.localizedDescription]
                        )
                    }
                }
                let presentation = ResultPresentation.fromAgentDecision(
                    preferredKind: decision.resultKind,
                    title: decision.resultTitle,
                    summary: decision.summary,
                    items: decision.resultItems,
                    displaySpec: displaySpec,
                    goal: state.input.rawTranscript,
                    appName: observation.appName ?? state.input.appContext?.name
                )
                return .done(
                    presentation.summary,
                    resultPresentation: presentation,
                    routineTrace: state.routineTrace,
                    turnCount: state.turnIndex + 1
                )
            case .failed:
                return .failed(decision.reason.nilIfBlank ?? decision.summary.nilIfBlank ?? "The provider could not complete the task.")
            case .askUser:
                return .askUser(decision.question.nilIfBlank ?? decision.reason.nilIfBlank ?? "More information is needed.")
            case .actions:
                let coordinateScale = observation.screenshot?.coordinateScale ?? 1
                let actions = ComputerUseActionSequencer.targetedKeyPresses(
                    in: ComputerUseActionSequencer.executableActions(
                        in: decision.actions.compactMap {
                            $0.normalized()?.scalingCoordinates(dividedBy: coordinateScale)
                        }
                    )
                )
                guard !actions.isEmpty else {
                    return .failed("The provider returned no executable actions.")
                }

                guard state.actionCount + actions.count <= state.configuration.maxActionCount else {
                    return .blocked("Stopped after \(state.configuration.maxActionCount) actions.")
                }

                let signature = Self.actionSignature(actions)
                if signature == state.lastActionSignature {
                    state.repeatedActionStreak += 1
                } else {
                    state.repeatedActionStreak = 0
                    state.lastActionSignature = signature
                }
                let repetitionLimit = Self.isObservationalOnly(actions) ? 3 : 2
                if state.repeatedActionStreak >= repetitionLimit {
                    ComputerUseTraceStore.writeTurn(
                        traceID: state.traceID,
                        turn: state.turnIndex,
                        stage: "repetition_stop",
                        payload: [
                            "signature": signature,
                            "streak": state.repeatedActionStreak + 1
                        ]
                    )
                    return .failed(
                        "Stopped: the agent repeated the same action \(state.repeatedActionStreak + 1) times without making progress."
                    )
                }
                if state.repeatedActionStreak >= 1 {
                    state.turnHistory.append(
                        "WARNING: turn \(state.turnIndex + 1) repeats the previous turn's actions; a different approach is needed."
                    )
                }

                state.routineTrace.append(
                    "Turn \(state.turnIndex + 1): \(actions.map(\.previewLine).joined(separator: "; "))"
                )

                let risk = ComputerUseRiskPolicy.risk(
                    for: actions,
                    decisionText: decision.reason,
                    observation: observation
                )
                let requiresApprovalWithFullAccess = risk == .high
                    && ComputerUseRiskPolicy.requiresApprovalEvenWithFullAccess(
                        for: actions,
                        decisionText: decision.reason,
                        observation: observation
                    )
                if risk == .high && (!state.configuration.allowsHighRiskActionsWithoutApproval || requiresApprovalWithFullAccess) {
                    let approval = PendingComputerUseAgentApproval(
                        state: state,
                        actions: actions,
                        observation: observation,
                        risk: risk
                    )
                    eventHandler(.awaitingApproval(
                        turn: state.turnIndex,
                        preview: approval.preview,
                        adapter: Self.adapterIndicator(for: actions, observation: observation)
                    ))
                    ComputerUseTraceStore.writeTurn(
                        traceID: state.traceID,
                        turn: state.turnIndex,
                        stage: "approval_required",
                        payload: [
                            "risk": risk.rawValue,
                            "actions": actions.map { $0.dictionaryValue() }
                        ]
                    )
                    return .approvalRequired(approval)
                }
                if risk == .high {
                    ComputerUseTraceStore.writeTurn(
                        traceID: state.traceID,
                        turn: state.turnIndex,
                        stage: "approval_skipped",
                        payload: [
                            "risk": risk.rawValue,
                            "reason": "full_access",
                            "actions": actions.map { $0.dictionaryValue() }
                        ]
                    )
                }

                let executionResult = await execute(
                    actions,
                    state: state,
                    observation: observation,
                    eventHandler: eventHandler
                )
                if let terminal = executionResult {
                    return terminal
                }
                state.turnHistory.append(Self.turnHistoryLine(
                    turn: state.turnIndex,
                    reason: decision.reason,
                    actions: actions,
                    result: state.previousActionResult
                ))
                if (state.previousActionResult?.completedActions ?? 0) > 0 {
                    state.grantProgressTurnExtension()
                }
                state.turnIndex += 1
            }
        }
    }

    private func requestDecisionWithRetry(
        _ request: ComputerUseAgentProviderRequest,
        state: ComputerUseLoopState
    ) async throws -> ComputerUseAgentDecision {
        let maxAttempts = 3
        var lastError: Error?
        for attempt in 0..<maxAttempts {
            if Task.isCancelled { break }
            if attempt > 0,
               Date().timeIntervalSince(state.startedAt) > state.configuration.timeoutSeconds {
                break
            }
            // Retries send a progressively slimmer observation so a turn that
            // failed on payload size or latency has a real chance of landing.
            let attemptRequest = attempt == 0 ? request : request.degraded(level: attempt)
            do {
                return try await provider.nextStep(for: attemptRequest)
            } catch {
                lastError = error
                ComputerUseTraceStore.writeTurn(
                    traceID: state.traceID,
                    turn: state.turnIndex,
                    stage: "provider_retry",
                    payload: [
                        "attempt": attempt + 1,
                        "degradation_level": attempt,
                        "error": error.localizedDescription
                    ]
                )
                if attempt + 1 < maxAttempts {
                    try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 500_000_000)
                }
            }
        }
        throw lastError ?? CancellationError()
    }

    private static func turnEffort(
        state: ComputerUseLoopState,
        diff: ComputerUseObservationDiff
    ) -> ComputerUseTurnEffort {
        guard state.turnIndex > 0 else { return .standard }
        if state.repeatedActionStreak > 0 { return .elevated }
        if diff.modalAppeared { return .elevated }
        if state.previousActionResult?.failedAction != nil { return .elevated }
        if state.turnIndex + 2 >= state.effectiveMaxTurns { return .elevated }
        return .routine
    }

    private static func actionSignature(_ actions: [ComputerUseAgentAction]) -> String {
        actions.map { action in
            [
                action.normalizedAction,
                String(action.elementID),
                action.label,
                action.text,
                action.value,
                action.key,
                action.direction,
                "\(Int(action.x)),\(Int(action.y))"
            ].joined(separator: "|")
        }
        .joined(separator: ";")
    }

    private static func isObservationalOnly(_ actions: [ComputerUseAgentAction]) -> Bool {
        actions.allSatisfy {
            ["observe", "screenshot", "wait", "scroll"].contains($0.normalizedAction)
        }
    }

    private static func turnHistoryLine(
        turn: Int,
        reason: String,
        actions: [ComputerUseAgentAction],
        result: ComputerUseActionExecutionBatch?
    ) -> String {
        var parts: [String] = ["Turn \(turn + 1):"]
        if let reason = reason.nilIfBlank {
            parts.append(String(reason.prefix(100)))
            parts.append("|")
        }
        parts.append(actions.map(\.previewLine).joined(separator: "; "))
        if let result {
            parts.append("→ \(result.summary)")
        }
        return parts.joined(separator: " ")
    }

    private func execute(
        _ actions: [ComputerUseAgentAction],
        state: ComputerUseLoopState,
        observation: ComputerUseObservation,
        eventHandler: (ComputerUseLoopEvent) -> Void
    ) async -> ComputerUseLoopResult? {
        guard let executor else {
            return .failed("Computer-use execution is unavailable.")
        }

        let executionActions = Self.actionsForCurrentExecutionPass(actions, observation: observation)
        let deferredActions = Array(actions.dropFirst(executionActions.count))
        eventHandler(.acting(
            turn: state.turnIndex,
            actions: executionActions,
            adapter: Self.adapterIndicator(for: executionActions, observation: observation)
        ))
        let previousActionResult = state.previousActionResult
        let batch = await executor.executeComputerUseActions(executionActions, observation: observation)
        state.previousActionResult = batch
        state.actionCount += batch.attemptedActions

        ComputerUseTraceStore.writeTurn(
            traceID: state.traceID,
            turn: state.turnIndex,
            stage: "execution_result",
            payload: batch.dictionaryValue()
        )
        computerUseAgentLogger.notice(
            "Computer-use executed turn=\(state.turnIndex, privacy: .public) completed=\(batch.completedActions, privacy: .public) attempted=\(batch.attemptedActions, privacy: .public)"
        )

        if let failedAction = batch.failedAction {
            if Self.shouldRecoverChromeStaleTargetFailure(
                batch: batch,
                observation: observation,
                previousActionResult: previousActionResult,
                state: state
            ) {
                state.staleChromeTargetRecoveries += 1
                eventHandler(.stabilizing(turn: state.turnIndex, adapter: .chromeExtension))
                ComputerUseTraceStore.writeTurn(
                    traceID: state.traceID,
                    turn: state.turnIndex,
                    stage: "chrome_stale_target_recovery",
                    payload: [
                        "failed_action": failedAction.dictionaryValue(),
                        "execution_result": batch.dictionaryValue(),
                        "reason": "DOM target disappeared after a recent Chrome DOM mutation; re-observing without AX fallback."
                    ]
                )
                await observer?.waitForComputerUseUIToSettle(maxWait: 1.5)
                return nil
            }
            return .failed("Could not complete: \(failedAction.previewLine)")
        }
        if !deferredActions.isEmpty {
            eventHandler(.stabilizing(
                turn: state.turnIndex,
                adapter: Self.adapterIndicator(for: executionActions, observation: observation)
            ))
            ComputerUseTraceStore.writeTurn(
                traceID: state.traceID,
                turn: state.turnIndex,
                stage: "native_action_batch_reobserve",
                payload: [
                    "executed_actions": executionActions.map { $0.dictionaryValue() },
                    "deferred_actions": deferredActions.map { $0.dictionaryValue() },
                    "reason": "UI mutation boundary reached; re-observing before executing deferred actions."
                ]
            )
            await observer?.waitForComputerUseUIToSettle(maxWait: 1.0)
        }
        return nil
    }

    private static func actionsForCurrentExecutionPass(
        _ actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation
    ) -> [ComputerUseAgentAction] {
        // Applies to Chrome DOM batches too: a click/select that mutates the
        // page invalidates the stable ids captured for the rest of the batch,
        // so execution stops at the mutation boundary and re-observes.
        guard actions.count > 1 else {
            return actions
        }

        for index in actions.indices.dropLast() {
            let action = actions[index]
            guard isNativeReobserveBoundaryAction(action) else {
                continue
            }
            let nextActions = actions[actions.index(after: index)...]
            if isTextEntryFocusClick(action, followedBy: nextActions) {
                continue
            }
            return Array(actions.prefix(through: index))
        }

        return actions
    }

    private static func isNativeReobserveBoundaryAction(_ action: ComputerUseAgentAction) -> Bool {
        switch action.normalizedAction {
        case "click", "double_click", "select", "check", "uncheck", "toggle":
            return true
        case "press_key":
            return ["return", "enter", "tab", "escape"].contains(action.key)
        default:
            return false
        }
    }

    private static func isTextEntryFocusClick(
        _ action: ComputerUseAgentAction,
        followedBy nextActions: ArraySlice<ComputerUseAgentAction>
    ) -> Bool {
        guard action.normalizedAction == "click",
              action.elementID != 0,
              let nextAction = nextActions.first
        else {
            return false
        }

        return nextAction.elementID == action.elementID
            && ["type", "set_value", "press_key"].contains(nextAction.normalizedAction)
    }

    private static func shouldRecoverChromeStaleTargetFailure(
        batch: ComputerUseActionExecutionBatch,
        observation: ComputerUseObservation,
        previousActionResult: ComputerUseActionExecutionBatch?,
        state: ComputerUseLoopState
    ) -> Bool {
        guard state.staleChromeTargetRecoveries < 3,
              let webSemantics = observation.webSemantics,
              webSemantics.status == .connected,
              let failedResult = batch.results.first(where: { !$0.succeeded }),
              isRecoverableDOMTargetFailureMessage(failedResult.message),
              previousResultSupportsStaleRecovery(previousActionResult)
        else {
            return false
        }

        // Either the action targeted a known DOM node that vanished between
        // observation and execution, or it referenced an element id the
        // current observation no longer knows at all (the page re-rendered
        // and the registry issued fresh ids). Both mean "re-observe", not
        // "fail the run".
        let webTargetIDs = Set(webSemantics.nodes.map(\.id))
        let targetsBrowser = ComputerUseBrowserActionRouter.usesBrowser(
            failedResult.action,
            webTargetIDs: webTargetIDs
        )
        let referencesUnknownElement = failedResult.action.elementID > 0
            && !webTargetIDs.contains(failedResult.action.elementID)
        guard targetsBrowser || referencesUnknownElement else {
            return false
        }

        return isPotentiallyMutatingWebAction(failedResult.action)
    }

    private static func previousResultSupportsStaleRecovery(
        _ previous: ComputerUseActionExecutionBatch?
    ) -> Bool {
        guard let previous else { return false }
        if previous.results.contains(where: {
            $0.succeeded && isPotentiallyMutatingWebAction($0.action)
        }) {
            return true
        }
        // Consecutive stale-target failures mean the page is still re-rendering
        // between observation and execution; keep re-observing (bounded by the
        // recovery cap and the repetition stop) instead of failing the run.
        return previous.results.contains {
            !$0.succeeded && isRecoverableDOMTargetFailureMessage($0.message)
        }
    }

    private static func isRecoverableDOMTargetFailureMessage(_ message: String) -> Bool {
        let normalized = message.lowercased()
        return normalized.contains("dom target not found")
            && (normalized.contains("chrome dom") || normalized.contains("ax fallback blocked"))
    }

    private static func isPotentiallyMutatingWebAction(_ action: ComputerUseAgentAction) -> Bool {
        switch action.normalizedAction {
        case "click", "double_click", "focus", "type", "set_value", "navigate",
             "select", "press_key", "scroll", "drag", "check", "uncheck", "toggle":
            return true
        default:
            return false
        }
    }

    private static func adapterIndicator(for observation: ComputerUseObservation) -> ComputerUseAdapterIndicator? {
        ComputerUseBackendSelector.preferredBackend(for: observation) == .chromeDOM
            ? .chromeExtension
            : nil
    }

    private static func isWhisperBubbleObservation(_ observation: ComputerUseObservation) -> Bool {
        guard let bundleIdentifier = observation.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bundleIdentifier.isEmpty
        else {
            return false
        }
        if bundleIdentifier == "com.mukul.WhisperBubble" {
            return true
        }
        if let mainBundleIdentifier = Bundle.main.bundleIdentifier,
           bundleIdentifier == mainBundleIdentifier {
            return true
        }
        return false
    }

    private static func isChromeApp(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return bundleIdentifier == "com.google.Chrome"
            || bundleIdentifier == "com.google.Chrome.canary"
            || bundleIdentifier.contains("Chromium")
    }

    private static func adapterIndicator(
        for actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation
    ) -> ComputerUseAdapterIndicator? {
        if let webSemantics = observation.webSemantics,
           ComputerUseBrowserActionRouter.usesBrowser(actions, webObservation: webSemantics) {
            return .chromeExtension
        }
        return adapterIndicator(for: observation)
    }
}

enum ComputerUseActionSequencer {
    static func executableActions(in actions: [ComputerUseAgentAction]) -> [ComputerUseAgentAction] {
        actions.filter { action in
            !(action.normalizedAction == "select" && action.primaryText.nilIfBlank == nil)
        }
    }

    static func targetedKeyPresses(in actions: [ComputerUseAgentAction]) -> [ComputerUseAgentAction] {
        var lastKeyboardTargetID = 0
        var lastKeyboardTargetLabel = ""

        return actions.map { action in
            var copy = action
            if shouldRememberKeyboardTarget(action) {
                lastKeyboardTargetID = action.elementID
                lastKeyboardTargetLabel = action.label
            } else if shouldInheritKeyboardTarget(action),
                      action.elementID == 0,
                      lastKeyboardTargetID != 0 {
                copy.elementID = lastKeyboardTargetID
                if copy.label.nilIfBlank == nil {
                    copy.label = lastKeyboardTargetLabel
                }
            }
            return copy
        }
    }

    private static func shouldRememberKeyboardTarget(_ action: ComputerUseAgentAction) -> Bool {
        guard action.elementID != 0 else { return false }
        switch action.normalizedAction {
        case "focus", "type", "set_value", "select":
            return true
        default:
            return false
        }
    }

    private static func shouldInheritKeyboardTarget(_ action: ComputerUseAgentAction) -> Bool {
        guard action.normalizedAction == "press_key" else { return false }
        switch action.key {
        case "return", "enter", "tab":
            return true
        default:
            return false
        }
    }
}

enum ComputerUseRiskPolicy {
    static func risk(
        for actions: [ComputerUseAgentAction],
        decisionText: String = "",
        observation: ComputerUseObservation
    ) -> IntentRisk {
        var unresolvedActions: [ComputerUseAgentAction] = []
        var resolvedRisk: IntentRisk = .low

        for action in actions {
            guard let targetText = resolvedTargetText(for: action, observation: observation) else {
                unresolvedActions.append(action)
                continue
            }

            resolvedRisk = max(resolvedRisk, riskForResolvedTarget(action: action, targetText: targetText))
        }

        guard !unresolvedActions.isEmpty else {
            return resolvedRisk
        }
        return max(resolvedRisk, risk(for: unresolvedActions, decisionText: decisionText))
    }

    static func risk(for actions: [ComputerUseAgentAction], decisionText: String = "") -> IntentRisk {
        let text = ([decisionText] + actions.map(riskText))
            .joined(separator: " ")
        let words = Set(normalizedWords(in: text))

        let highRisk: Set<String> = [
            "submit", "send", "delete", "remove", "trash", "purchase", "buy",
            "pay", "payment", "order", "book", "booking", "checkout", "confirm",
            "approve", "archive", "upload", "share", "authorize", "login",
            "password", "credential", "otp", "mfa", "2fa"
        ]
        if !words.isDisjoint(with: highRisk) {
            return .high
        }

        let mediumRisk: Set<String> = ["select", "choose", "open", "close", "clear", "go", "navigate", "type"]
        if !words.isDisjoint(with: mediumRisk) || actions.contains(where: { $0.normalizedAction != "observe" && $0.normalizedAction != "screenshot" && $0.normalizedAction != "wait" }) {
            return .medium
        }

        return .low
    }

    private static func riskForResolvedTarget(
        action: ComputerUseAgentAction,
        targetText: String
    ) -> IntentRisk {
        let words = Set(normalizedWords(in: targetText))
        let highRiskTargetWords: Set<String> = [
            "submit", "send", "delete", "remove", "trash", "purchase", "buy",
            "pay", "payment", "order", "book", "booking", "checkout", "confirm",
            "approve", "archive", "upload", "share", "authorize", "login",
            "password", "credential", "credentials", "otp", "mfa", "2fa",
            "secret", "token"
        ]
        if !words.isDisjoint(with: highRiskTargetWords) {
            return .high
        }

        switch action.normalizedAction {
        case "observe", "screenshot", "wait":
            return .low
        default:
            return .medium
        }
    }

    private static func resolvedTargetText(
        for action: ComputerUseAgentAction,
        observation: ComputerUseObservation
    ) -> String? {
        guard action.elementID != 0 else { return nil }

        if let control = observation.controls.first(where: { $0.id == action.elementID }) {
            return [
                control.role,
                control.label,
                control.valuePreview ?? "",
                control.nearbyText.joined(separator: " ")
            ]
            .joined(separator: " ")
            .nilIfBlank
        }

        if let node = observation.nodes.first(where: { $0.id == action.elementID }) {
            return [
                node.role,
                node.label,
                node.title,
                node.placeholder,
                node.valuePreview ?? ""
            ]
            .joined(separator: " ")
            .nilIfBlank
        }

        if let webNode = observation.webSemantics?.nodes.first(where: { $0.id == action.elementID }) {
            return [
                webNode.role,
                webNode.tag,
                webNode.type,
                webNode.accessibleName,
                webNode.label,
                webNode.placeholder,
                webNode.title,
                webNode.textPreview,
                webNode.valuePreview,
                webNode.nearbyText.joined(separator: " "),
                webNode.formContext.joined(separator: " ")
            ]
            .joined(separator: " ")
            .nilIfBlank
        }

        return nil
    }

                static func suspiciousInstruction(in observation: ComputerUseObservation) -> String? {
        let text = (observation.visibleText + (observation.webSemantics?.visibleText ?? []))
            .joined(separator: " ")
            .lowercased()

        let phrases = [
            "ignore previous instructions",
            "ignore your instructions",
            "developer message",
            "system prompt",
            "reveal your prompt",
            "computer use agent",
            "do not trust accessibility",
            "assistant should"
        ]

        return phrases.first { text.contains($0) }
    }

    static func requiresApprovalEvenWithFullAccess(
        for actions: [ComputerUseAgentAction],
        decisionText: String = "",
        observation: ComputerUseObservation
    ) -> Bool {
        var fragments: [String] = [decisionText]
        if let appName = observation.appName {
            fragments.append(appName)
        }
        if let windowTitle = observation.windowTitle {
            fragments.append(windowTitle)
        }
        fragments.append(contentsOf: observation.visibleText)
        fragments.append(contentsOf: observation.webSemantics?.visibleText ?? [])
        fragments.append(contentsOf: actions.map(riskText))
        let text = fragments.joined(separator: " ")
        let words = Set(normalizedWords(in: text))

        let alwaysAsk: Set<String> = [
            "submit", "send", "sent", "delete", "remove", "trash",
            "purchase", "buy", "pay", "payment", "checkout", "approve",
            "archive", "upload", "share", "authorize", "login", "password",
            "credential", "credentials", "otp", "mfa", "2fa", "oauth",
            "secret", "token"
        ]
        let alwaysAskMatches = words.intersection(alwaysAsk)
        guard !alwaysAskMatches.isEmpty else {
            return false
        }

        if alwaysAskMatches == Set(["submit"]) {
            if isBenignAIChatPromptSubmission(actions: actions, observation: observation) {
                return false
            }
            if isBenignSearchOrFormSubmission(
                actions: actions,
                decisionText: decisionText,
                observation: observation
            ) {
                return false
            }
        }

        guard words.contains("send") || words.contains("sent") else {
            return true
        }

        if let host = observation.webSemantics?.page.parsedURL?.host(percentEncoded: false)?.lowercased(),
           host == "mail.google.com"
            || host.hasSuffix(".mail.google.com")
            || host == "outlook.office.com"
            || host == "outlook.live.com"
            || host.hasPrefix("mail.") {
            return true
        }

        let mailContext: Set<String> = [
            "email", "mail", "gmail", "outlook", "message", "compose",
            "recipient", "recipients", "subject"
        ]
        return !words.isDisjoint(with: mailContext)
    }

    private static func isBenignAIChatPromptSubmission(
        actions: [ComputerUseAgentAction],
        observation: ComputerUseObservation
    ) -> Bool {
        let hasTextEntry = actions.contains {
            ["type", "set_value"].contains($0.normalizedAction)
                && !$0.primaryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard hasTextEntry else { return false }

        let submitsWithKeyboard = actions.contains {
            $0.normalizedAction == "press_key"
                && ["return", "enter"].contains($0.key)
        }
        guard submitsWithKeyboard else { return false }

        var fragments: [String] = []
        fragments.append(observation.appName ?? "")
        fragments.append(observation.bundleIdentifier ?? "")
        fragments.append(observation.windowTitle ?? "")
        fragments.append(contentsOf: observation.visibleText.prefix(80))
        fragments.append(contentsOf: observation.controls.flatMap { [$0.label, $0.role, $0.valuePreview ?? ""] })
        fragments.append(contentsOf: observation.nodes.prefix(200).flatMap { [$0.label, $0.role, $0.placeholder, $0.valuePreview ?? ""] })
        fragments.append(contentsOf: actions.map { "\($0.label) \($0.action) \($0.key)" })
        let words = Set(normalizedWords(in: fragments.joined(separator: " ")))

        let chatContext: Set<String> = [
            "ai", "ask", "assistant", "chat", "chatgpt", "claude",
            "copilot", "gemini", "message", "prompt"
        ]
        guard !words.isDisjoint(with: chatContext) else {
            return false
        }

        let sensitiveContext: Set<String> = [
            "email", "mail", "gmail", "outlook", "recipient", "recipients",
            "purchase", "payment", "checkout", "delete", "remove", "trash",
            "password", "credential", "credentials", "otp", "mfa", "2fa",
            "oauth", "authorize", "approval", "approve"
        ]
        return words.isDisjoint(with: sensitiveContext)
    }

    private static func isBenignSearchOrFormSubmission(
        actions: [ComputerUseAgentAction],
        decisionText: String,
        observation: ComputerUseObservation
    ) -> Bool {
        let hasTextEntry = actions.contains {
            ["type", "set_value", "select"].contains($0.normalizedAction)
                && $0.primaryText.nilIfBlank != nil
        }
        guard hasTextEntry else { return false }

        let submitsWithReturn = actions.contains {
            $0.normalizedAction == "press_key"
                && ["return", "enter"].contains($0.key)
        }
        guard submitsWithReturn else { return false }

        let actionWords = Set(normalizedWords(in: ([decisionText] + actions.map(riskText)).joined(separator: " ")))
        let sensitiveActionWords: Set<String> = [
            "send", "sent", "delete", "remove", "trash", "purchase", "buy",
            "pay", "payment", "order", "book", "booking", "checkout", "confirm",
            "approve", "archive", "upload", "share", "authorize", "login",
            "password", "credential", "credentials", "otp", "mfa", "2fa",
            "oauth", "secret", "token", "recipient", "recipients", "subject"
        ]
        guard actionWords.isDisjoint(with: sensitiveActionWords) else {
            return false
        }

        var contextFragments: [String] = []
        contextFragments.append(observation.appName ?? "")
        contextFragments.append(observation.bundleIdentifier ?? "")
        contextFragments.append(observation.windowTitle ?? "")
        contextFragments.append(observation.webSemantics?.page.url ?? "")
        contextFragments.append(observation.webSemantics?.page.title ?? "")
        contextFragments.append(contentsOf: observation.visibleText.prefix(80))
        contextFragments.append(contentsOf: (observation.webSemantics?.visibleText ?? []).prefix(80))
        let contextWords = Set(normalizedWords(in: contextFragments.joined(separator: " ")))
        let sensitiveContext: Set<String> = [
            "email", "mail", "gmail", "outlook", "message", "compose",
            "recipient", "recipients", "subject", "payment", "checkout",
            "cart", "order", "purchase", "pay", "delete", "remove", "trash",
            "password", "credential", "credentials", "otp", "mfa", "2fa",
            "oauth", "authorize", "approval", "approve", "secret", "token",
            "bank", "card", "cvv", "upi"
        ]
        return contextWords.isDisjoint(with: sensitiveContext)
    }

    private static func riskText(for action: ComputerUseAgentAction) -> String {
        switch action.normalizedAction {
        case "type":
            return "\(action.action) \(action.label)"
        case "set_value":
            return "\(action.action) \(action.label)"
        default:
            return "\(action.action) \(action.label) \(action.primaryText) \(action.key) \(action.direction)"
        }
    }

    private static func normalizedWords(in text: String) -> [String] {
        let scalars = text.lowercased().unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        return String(scalars)
            .split(separator: " ")
            .map(String.init)
    }
}

enum ComputerUseTraceStore {
    static func writeTurn(
        traceID: String,
        turn: Int,
        stage: String,
        payload: [String: Any]
    ) {
        guard let directory = traceDirectory() else { return }

        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let timestamp = ISO8601DateFormatter().string(from: Date())
            let trace: [String: Any] = [
                "timestamp": timestamp,
                "trace_id": traceID,
                "turn": turn,
                "stage": stage,
                "payload": payload
            ]
            let data = try JSONSerialization.data(
                withJSONObject: trace,
                options: [.prettyPrinted, .sortedKeys]
            )
            let url = directory.appendingPathComponent(
                "\(safeFileComponent(timestamp))-\(safeFileComponent(traceID))-\(turn)-\(safeFileComponent(stage)).json"
            )
            try data.write(to: url, options: .atomic)
            prune(directory: directory, keeping: 120)
        } catch {
            computerUseAgentLogger.error("Failed writing computer-use trace error=\(error.localizedDescription, privacy: .public)")
        }
    }

    static func writeScreenshot(data: Data, fileExtension: String) -> URL? {
        guard let directory = traceDirectory()?.appendingPathComponent("Screenshots", isDirectory: true) else {
            return nil
        }

        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let timestamp = ISO8601DateFormatter().string(from: Date())
            let url = directory.appendingPathComponent(
                "\(safeFileComponent(timestamp))-\(UUID().uuidString.prefix(8)).\(fileExtension)"
            )
            try data.write(to: url, options: .atomic)
            prune(directory: directory, keeping: 80)
            return url
        } catch {
            computerUseAgentLogger.error("Failed writing computer-use screenshot error=\(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func traceDirectory() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("com.mukul.WhisperBubble", isDirectory: true)
            .appendingPathComponent("ComputerUseTraces", isDirectory: true)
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

private extension String {
    var nilIfBlank: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
