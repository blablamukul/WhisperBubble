import Foundation

enum ShortcutPressIntent: Equatable {
    case pushToTalk
    case doubleTapCandidate
}

enum ShortcutGesturePolicy {
    static let doubleTapWindow: TimeInterval = 0.35
    static let askHoldDelay: TimeInterval = 0.28

    static func pressIntent(
        now: Date,
        lastReleaseAt: Date?
    ) -> ShortcutPressIntent {
        guard let lastReleaseAt,
              now.timeIntervalSince(lastReleaseAt) <= doubleTapWindow
        else {
            return .pushToTalk
        }
        return .doubleTapCandidate
    }
}
