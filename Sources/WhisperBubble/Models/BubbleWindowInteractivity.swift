import Foundation

struct BubbleWindowInteractivity: Equatable {
    let acceptsMouseEvents: Bool
    let activatesApp: Bool

    static func policy(for mode: BubbleMode) -> BubbleWindowInteractivity {
        switch mode {
        case .editing, .awaitingApproval, .resultCard, .askAnswer:
            BubbleWindowInteractivity(acceptsMouseEvents: true, activatesApp: true)
        case .failed:
            BubbleWindowInteractivity(acceptsMouseEvents: true, activatesApp: false)
        case .observingApp, .planningApp, .actingApp, .controllingApp:
            BubbleWindowInteractivity(acceptsMouseEvents: true, activatesApp: false)
        default:
            BubbleWindowInteractivity(acceptsMouseEvents: false, activatesApp: false)
        }
    }
}
