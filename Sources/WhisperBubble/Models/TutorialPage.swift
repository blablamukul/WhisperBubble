import Foundation

struct TutorialPage: Equatable, Identifiable {
    let id: String
    let iconName: String
    let title: String
    let subtitle: String
    let examples: [String]

    static let pages: [TutorialPage] = [
        TutorialPage(
            id: "dictate",
            iconName: "waveform",
            title: "Dictate anywhere",
            subtitle: "Hold the shortcut, speak naturally, release to insert into the focused field.",
            examples: [
                "hello there",
                "running five minutes late send bubble"
            ]
        ),
        TutorialPage(
            id: "rewrite",
            iconName: "wand.and.sparkles",
            title: "Rewrite in context",
            subtitle: "Select text or dictate a style command and WhisperBubble can polish, shorten, or reshape it.",
            examples: [
                "make this warmer",
                "this is rough polish bubble"
            ]
        ),
        TutorialPage(
            id: "forms",
            iconName: "list.bullet.rectangle.portrait",
            title: "Fill fields by voice",
            subtitle: "Say labeled values and WhisperBubble maps them to visible form fields when Accessibility exposes them.",
            examples: [
                "fill this form name John email john@example.com",
                "country India form bubble"
            ]
        ),
        TutorialPage(
            id: "control",
            iconName: "cursorarrow.click.2",
            title: "Control apps carefully",
            subtitle: "Use computer, control, action, or agent commands for UI actions. High-risk actions ask first.",
            examples: [
                "click submit bubble",
                "select India from country computer bubble"
            ]
        )
    ]
}
