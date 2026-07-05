import XCTest
@testable import WhisperBubble

final class PersonalizationSettingsTests: XCTestCase {
    func testUpdatesExistingPersonalizationRowsByIdentity() {
        let vocabulary = PersonalVocabularyTerm(value: "KTS")
        let replacement = TextReplacementRule(trigger: "kts", replacement: "Kloud")
        let snippet = VoiceSnippet(trigger: "sign off", expansion: "Best")
        let profile = AppDictationProfileOverride(
            bundleIdentifier: "com.example.Old",
            defaultMode: .automatic,
            rewriteStyleHint: "",
            neverRewrite: false
        )
        var settings = PersonalizationSettings(
            vocabulary: [vocabulary],
            replacements: [replacement],
            snippets: [snippet],
            appProfiles: [profile]
        )

        settings.updateVocabularyTerm(vocabulary, value: " Kloud Tech Solutions ")
        settings.updateReplacement(replacement, trigger: " kts ", replacement: " Kloud Tech Solutions ")
        settings.updateSnippet(snippet, trigger: " sign off ", expansion: " Best,\nMukul ")
        settings.updateAppProfileOverride(
            profile,
            bundleIdentifier: " com.example.New ",
            defaultMode: .polished,
            rewriteStyleHint: " concise ",
            neverRewrite: true
        )

        XCTAssertEqual(settings.vocabulary, [
            PersonalVocabularyTerm(id: vocabulary.id, value: "Kloud Tech Solutions")
        ])
        XCTAssertEqual(settings.replacements, [
            TextReplacementRule(id: replacement.id, trigger: "kts", replacement: "Kloud Tech Solutions")
        ])
        XCTAssertEqual(settings.snippets, [
            VoiceSnippet(id: snippet.id, trigger: "sign off", expansion: "Best,\nMukul")
        ])
        XCTAssertEqual(settings.appProfiles, [
            AppDictationProfileOverride(
                id: profile.id,
                bundleIdentifier: "com.example.New",
                defaultMode: .polished,
                rewriteStyleHint: "concise",
                neverRewrite: true
            )
        ])
    }

    func testUpdatingAppProfileBundleRemovesDuplicateBundleOverride() {
        let oldProfile = AppDictationProfileOverride(
            bundleIdentifier: "com.example.Target",
            defaultMode: .raw,
            rewriteStyleHint: "old hint",
            neverRewrite: false
        )
        let editedProfile = AppDictationProfileOverride(
            bundleIdentifier: "com.example.Other",
            defaultMode: .automatic,
            rewriteStyleHint: "",
            neverRewrite: false
        )
        var settings = PersonalizationSettings(appProfiles: [oldProfile, editedProfile])

        settings.updateAppProfileOverride(
            editedProfile,
            bundleIdentifier: "COM.EXAMPLE.TARGET",
            defaultMode: .polished,
            rewriteStyleHint: "new hint",
            neverRewrite: true
        )

        XCTAssertEqual(settings.appProfiles, [
            AppDictationProfileOverride(
                id: editedProfile.id,
                bundleIdentifier: "COM.EXAMPLE.TARGET",
                defaultMode: .polished,
                rewriteStyleHint: "new hint",
                neverRewrite: true
            )
        ])
        XCTAssertEqual(
            AppDictationProfile.resolve(
                bundleIdentifier: "com.example.target",
                appName: "Target",
                personalizationSettings: settings
            ).rewriteStyle,
            "new hint"
        )
    }

    func testReplacementsRespectWordBoundaries() {
        let result = TranscriptPersonalization.applyReplacements(
            to: "kts is not skts",
            commandWord: "bubble",
            rules: [
                TextReplacementRule(trigger: "kts", replacement: "Kloud Tech Solutions")
            ]
        )

        XCTAssertEqual(result, "Kloud Tech Solutions is not skts")
    }

    func testReplacementsDoNotRewriteCommandWordSuffix() {
        let result = TranscriptPersonalization.applyReplacements(
            to: "kts bubble",
            commandWord: "bubble",
            rules: [
                TextReplacementRule(trigger: "kts", replacement: "Kloud Tech Solutions"),
                TextReplacementRule(trigger: "bubble", replacement: "balloon")
            ]
        )

        XCTAssertEqual(result, "Kloud Tech Solutions bubble")
    }

    func testVoiceSnippetExpandsBeforeRewriteCommands() {
        let result = DictationCommandParser.parse(
            "sign off bubble",
            commandsEnabled: true,
            commandWord: "bubble",
            voiceSnippets: [
                VoiceSnippet(trigger: "sign off", expansion: "Best,\nMukul")
            ]
        )

        XCTAssertEqual(result.action, .insert)
        XCTAssertEqual(result.text, "Best,\nMukul")
        XCTAssertTrue(result.usedCommand)
    }

    func testAppProfileOverrideSuppliesRewriteStyleHint() {
        let profile = AppDictationProfile.resolve(
            bundleIdentifier: "com.tinyspeck.slackmacgap",
            appName: "Slack",
            personalizationSettings: PersonalizationSettings(
                vocabulary: [],
                replacements: [],
                snippets: [],
                appProfiles: [
                    AppDictationProfileOverride(
                        bundleIdentifier: "com.tinyspeck.slackmacgap",
                        defaultMode: .polished,
                        rewriteStyleHint: "crisp internal update, no emoji",
                        neverRewrite: false
                    )
                ]
            )
        )

        XCTAssertEqual(profile.name, "Slack")
        XCTAssertEqual(profile.rewriteStyle, "crisp internal update, no emoji")
        XCTAssertEqual(profile.submitHint, "Return usually sends the message")
    }
}
