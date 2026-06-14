import Foundation

struct AppDictationProfile: Equatable {
    let name: String
    let rewriteStyle: String
    let submitHint: String

    static func resolve(bundleIdentifier: String?, appName: String?) -> AppDictationProfile {
        let bundle = bundleIdentifier?.lowercased() ?? ""
        let name = appName ?? "Focused app"

        if bundle.contains("slack") {
            return AppDictationProfile(
                name: "Slack",
                rewriteStyle: "friendly, concise, conversational, no email ceremony",
                submitHint: "Return usually sends the message"
            )
        }

        if bundle.contains("mail") {
            return AppDictationProfile(
                name: "Mail",
                rewriteStyle: "warm, polished, professional, preserve paragraph structure",
                submitHint: "Do not assume Return submits"
            )
        }

        if bundle.contains("xcode")
            || bundle.contains("cursor")
            || bundle.contains("vscode")
            || bundle.contains("visual-studio-code") {
            return AppDictationProfile(
                name: name,
                rewriteStyle: "developer-facing, precise, compact, preserve identifiers and code tokens",
                submitHint: "Do not assume Return submits"
            )
        }

        if bundle.contains("terminal") || bundle.contains("iterm") {
            return AppDictationProfile(
                name: name,
                rewriteStyle: "literal and command-safe, avoid smart rewrites unless explicitly requested",
                submitHint: "Return executes commands"
            )
        }

        if bundle.contains("messages") || bundle.contains("chat") {
            return AppDictationProfile(
                name: name,
                rewriteStyle: "short, natural, conversational",
                submitHint: "Return may send the message"
            )
        }

        return AppDictationProfile(
            name: name,
            rewriteStyle: "clear, natural, concise",
            submitHint: "Unknown submit behavior"
        )
    }
}
