import Foundation

enum BubbleMode: Equatable {
    case idle
    case preparing
    case reconnecting
    case listening
    case askListening
    case offlineListening
    case finishing
    case offlineTranscribing
    case editing
    case revising
    case inserted
    case insertedOffline
    case replaced
    case transcriptUpdateAvailable
    case advancedField
    case previousField
    case cleared
    case filledForm
    case observingApp
    case planningApp
    case actingApp
    case controllingApp
    case awaitingApproval
    case controlledApp
    case resultCard
    case askThinking
    case askAnswer
    case blocked(String)
    case copied
    case copiedRevision
    case cancelled
    case dismissed
    case undone
    case failed(String)

    var label: String {
        switch self {
        case .idle:
            "Ready"
        case .preparing:
            "Warming up"
        case .reconnecting:
            "Reconnecting"
        case .listening:
            "Listening"
        case .askListening:
            "Ask"
        case .offlineListening:
            "Offline"
        case .finishing:
            "Polishing"
        case .offlineTranscribing:
            "Transcribing Offline"
        case .editing:
            "Review"
        case .revising:
            "Revising"
        case .inserted:
            "Inserted"
        case .insertedOffline:
            "Inserted Offline"
        case .replaced:
            "Replaced"
        case .transcriptUpdateAvailable:
            "Full Transcript"
        case .advancedField:
            "Next Field"
        case .previousField:
            "Previous Field"
        case .cleared:
            "Cleared"
        case .filledForm:
            "Filled Form"
        case .observingApp:
            "Observing"
        case .planningApp:
            "Planning"
        case .actingApp:
            "Acting"
        case .controllingApp:
            "Controlling"
        case .awaitingApproval:
            "Approve Action"
        case .controlledApp:
            "Controlled App"
        case .resultCard:
            "Result"
        case .askThinking:
            "Asking"
        case .askAnswer:
            "Answer"
        case .blocked:
            "Blocked"
        case .copied:
            "Copied"
        case .copiedRevision:
            "Copied Revision"
        case .cancelled:
            "Cancelled"
        case .dismissed:
            "Cancelled"
        case .undone:
            "Undone"
        case .failed:
            "Could not complete"
        }
    }
}

extension BubbleMode {
    var isComputerUseStatusMode: Bool {
        switch self {
        case .observingApp, .planningApp, .actingApp, .controllingApp:
            return true
        default:
            return false
        }
    }

    var isResultCardMode: Bool {
        switch self {
        case .resultCard, .askAnswer:
            return true
        default:
            return false
        }
    }
}

enum HealthState: Equatable {
    case checking(String)
    case ready(String)
    case warning(String)

    var label: String {
        switch self {
        case .checking(let label), .ready(let label), .warning(let label):
            label
        }
    }
}

struct ApprovalRequest: Equatable {
    let title: String
    let message: String
    let preview: String
    let risk: IntentRisk
    let confirmTitle: String
    let cancelTitle: String
}

struct ComputerUseStatus: Equatable {
    enum Stage: String, Equatable {
        case observing
        case planning
        case acting
        case stabilizing
        case awaitingApproval
        case resuming

        var title: String {
            switch self {
            case .observing:
                "Reading App"
            case .planning:
                "Planning Step"
            case .acting:
                "Taking Action"
            case .stabilizing:
                "Waiting for Page"
            case .awaitingApproval:
                "Waiting Approval"
            case .resuming:
                "Resuming"
            }
        }
    }

    let stage: Stage
    let turn: Int
    let maxTurns: Int
    let detail: String
    let appName: String
    let goalSummary: String
    let isFullAccess: Bool
    let adapter: ComputerUseAdapterIndicator?

    var turnText: String {
        "Step \(min(turn + 1, maxTurns)) of \(maxTurns)"
    }

    var accessText: String {
        isFullAccess ? "Full Access" : "Ask"
    }
}
