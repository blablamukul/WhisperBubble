import Foundation
import OSLog

private let computerHarnessLogger = Logger(
    subsystem: "com.mukul.WhisperBubble",
    category: "ComputerUseHarness"
)

protocol ComputerUsePlanning: Sendable {
    func planComputerUse(_ request: ComputerUseRequest) async throws -> ComputerUsePlan
}

struct LLMComputerUsePlanner: ComputerUsePlanning {
    let settings: LLMSettings
    let codexConfig: CodexProxyConfig

    func planComputerUse(_ request: ComputerUseRequest) async throws -> ComputerUsePlan {
        try await LLMService(settings: settings, codexConfig: codexConfig)
            .planComputerUse(request)
    }
}

struct PreparedComputerUseAction: Equatable {
    let rawTranscript: String
    let steps: [ComputerUseStep]
    let preview: String
    let risk: IntentRisk
    let requiresApproval: Bool
}

struct ComputerUseHarness<Planner: ComputerUsePlanning>: Sendable {
    let planner: Planner
    var maxTurns: Int = 3

    func prepare(
        rawTranscript: String,
        commandWord: String,
        visibleControls: [ComputerUseControlDescriptor],
        appName: String?,
        bundleIdentifier: String?
    ) async throws -> PreparedComputerUseAction {
        let request = ComputerUseRequest(
            rawTranscript: rawTranscript,
            commandWord: commandWord,
            visibleControls: visibleControls,
            appName: appName,
            bundleIdentifier: bundleIdentifier
        )
        let plan = try await planner.planComputerUse(request)
        let repairedSteps = ComputerUsePlanRepair.repairedSteps(
            for: plan.steps,
            rawTranscript: rawTranscript,
            visibleControls: visibleControls
        )
        if repairedSteps != plan.steps {
            computerHarnessLogger.notice(
                "Computer use repaired plan originalSteps=\(plan.steps.count, privacy: .public) repairedSteps=\(repairedSteps.count, privacy: .public)"
            )
        }

        let risk = IntentRouter.policyRisk(forComputerUse: rawTranscript, steps: repairedSteps)
        let preview = repairedSteps
            .map(Self.previewLine)
            .joined(separator: "\n")

        return PreparedComputerUseAction(
            rawTranscript: rawTranscript,
            steps: repairedSteps,
            preview: preview,
            risk: risk,
            requiresApproval: risk == .high
        )
    }

    static func previewLine(_ step: ComputerUseStep) -> String {
        switch step.action {
        case "click":
            return "Click \(step.label.nilIfEmpty ?? "control")"
        case "focus":
            return "Focus \(step.label.nilIfEmpty ?? "control")"
        case "type":
            let label = step.label.nilIfEmpty ?? "field"
            return "Type into \(label)"
        case "select":
            let label = step.label.nilIfEmpty ?? "control"
            return step.value.isEmpty ? "Select \(label)" : "Select \(step.value) in \(label)"
        case "press_key":
            return "Press \(step.key.nilIfEmpty ?? "key")"
        case "scroll":
            return "Scroll \(step.direction.nilIfEmpty ?? "view")"
        case "check":
            return "Check \(step.label.nilIfEmpty ?? "control")"
        case "uncheck":
            return "Uncheck \(step.label.nilIfEmpty ?? "control")"
        case "toggle":
            return "Toggle \(step.label.nilIfEmpty ?? "control")"
        default:
            return step.label.nilIfEmpty ?? step.action
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
