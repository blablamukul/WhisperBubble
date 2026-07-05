import Foundation

enum AdvancedSettingsStore {
    private static let prewarmEnabledKey = "WhisperBubble.advanced.prewarmEnabled"
    private static let metricsOptOutKey = "WhisperBubble.advanced.metricsOptOut"

    static func loadPrewarmEnabled() -> Bool {
        guard UserDefaults.standard.object(forKey: prewarmEnabledKey) != nil else {
            return true
        }
        return UserDefaults.standard.bool(forKey: prewarmEnabledKey)
    }

    static func savePrewarmEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: prewarmEnabledKey)
    }

    static func loadMetricsOptOut() -> Bool {
        UserDefaults.standard.bool(forKey: metricsOptOutKey)
    }

    static func saveMetricsOptOut(_ optOut: Bool) {
        UserDefaults.standard.set(optOut, forKey: metricsOptOutKey)
    }
}
