import Foundation

struct AppDictationProfile: Equatable {
    let name: String
    let rewriteStyle: String
    let submitHint: String

    static func resolve(bundleIdentifier: String?, appName: String?) -> AppDictationProfile {
        resolve(
            bundleIdentifier: bundleIdentifier,
            appName: appName,
            personalizationSettings: PersonalizationSettingsStore.load()
        )
    }

    static func resolve(
        bundleIdentifier: String?,
        appName: String?,
        personalizationSettings: PersonalizationSettings
    ) -> AppDictationProfile {
        let bundle = bundleIdentifier?.lowercased() ?? ""
        let name = appName ?? "Focused app"
        let userOverride = personalizationSettings.appProfiles.first {
            !$0.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && $0.bundleIdentifier.lowercased() == bundle
        }

        let baseProfile: AppDictationProfile
        if bundle.contains("slack") {
            baseProfile = AppDictationProfile(
                name: "Slack",
                rewriteStyle: "friendly, concise, conversational, no email ceremony",
                submitHint: "Return usually sends the message"
            )
        } else if bundle.contains("mail") {
            baseProfile = AppDictationProfile(
                name: "Mail",
                rewriteStyle: "warm, polished, professional, preserve paragraph structure",
                submitHint: "Do not assume Return submits"
            )
        } else if bundle.contains("xcode")
            || bundle.contains("cursor")
            || bundle.contains("vscode")
            || bundle.contains("visual-studio-code") {
            baseProfile = AppDictationProfile(
                name: name,
                rewriteStyle: "developer-facing, precise, compact, preserve identifiers and code tokens",
                submitHint: "Do not assume Return submits"
            )
        } else if bundle.contains("terminal") || bundle.contains("iterm") {
            baseProfile = AppDictationProfile(
                name: name,
                rewriteStyle: "literal and command-safe, avoid smart rewrites unless explicitly requested",
                submitHint: "Return executes commands"
            )
        } else if bundle.contains("messages") || bundle.contains("chat") {
            baseProfile = AppDictationProfile(
                name: name,
                rewriteStyle: "short, natural, conversational",
                submitHint: "Return may send the message"
            )
        } else {
            baseProfile = AppDictationProfile(
                name: name,
                rewriteStyle: "clear, natural, concise",
                submitHint: "Unknown submit behavior"
            )
        }

        guard let userOverride,
              !userOverride.rewriteStyleHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return baseProfile
        }

        return AppDictationProfile(
            name: baseProfile.name,
            rewriteStyle: userOverride.rewriteStyleHint,
            submitHint: baseProfile.submitHint
        )
    }
}
