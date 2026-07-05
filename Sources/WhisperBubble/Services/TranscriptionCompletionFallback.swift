import Foundation

enum TranscriptionCompletionFallback {
    static let minimumDelay: TimeInterval = 3.5
    static let maximumDelay: TimeInterval = 12
    static let durationMultiplier: Double = 0.15

    static func timeout(forAudioDuration duration: TimeInterval) -> TimeInterval {
        min(max(minimumDelay, duration * durationMultiplier), maximumDelay)
    }
}
