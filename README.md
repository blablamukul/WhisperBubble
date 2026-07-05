# WhisperBubble

WhisperBubble is a menu bar push-to-talk transcription app for macOS. Hold your
configured shortcut, speak, release, and the app streams 24 kHz PCM audio to the
local Codex OpenAI proxy using `gpt-realtime-whisper`. The final transcript is
inserted into the focused text field via Accessibility when possible, with
pasteboard fallback when needed. If realtime is unavailable, WhisperBubble can
fall back to on-device speech recognition and keep the same insert/rewrite flow.

WhisperBubble is dictation-first, but the bubble also supports streaming Ask
Mode, dictation history, per-app/personal vocabulary settings, form fill,
last-insert revision, approval-gated computer use, and saved computer-use
routines.

The app reads `~/.codex/config.toml` at launch, refreshes it during health
checks, and refreshes it again before each dictation. It uses
`experimental_realtime_ws_base_url` or the configured provider `base_url` as the
proxy base. With your current setup that resolves to:

```text
http://127.0.0.1:37373/openai/v1
```

## Install

The user-facing installer is the drag-to-Applications DMG:

```bash
./script/package_dmg.sh
open dist/WhisperBubble-Installer.dmg
```

Drag `WhisperBubble.app` into `Applications`, then launch it from Applications.

## Develop

```bash
./script/build_and_run.sh
```

The built app bundle is staged at:

```text
dist/WhisperBubble.app
```

Common development commands:

```bash
swift test
swift build
./script/build_and_run.sh --verify
./script/build_and_run.sh install-run
./script/package_dmg.sh
```

## Permissions

macOS will ask for microphone permission. The app also needs Accessibility
permission so it can detect the focused target, paste dictated text, fill forms,
and perform explicit app-control commands in other apps.

The menu includes live checks for the proxy, microphone, Accessibility grant,
and current focused input target. Native Settings contains provider, dictation,
computer-use, personalization, history, metrics, prewarm, sound, and hands-free
controls. The menu stays slim: health, quick mode/language, Full Access,
History, Tutorial, Settings, and Quit. Tutorial opens in its own small window,
and the health row offers a targeted Fix action for the first failing check.

## Dictation Modes And Commands

The default mode is automatic: plain speech inserts as raw transcription, while
spoken intent can trigger rewrite modes for polished prose, bullets, email
replies, code comments, and selected text rewrites. The menu can still force a
mode when you want it, but normal use should not require switching modes.

Voice command suffixes are parsed locally. The command word defaults to
`bubble` and can be changed in the menu:

```text
hello there bubble              -> insert "hello there"
hello there enter bubble        -> insert, then press Return
hello there copy bubble         -> copy only
hello there scratch that bubble -> copy only and do not insert
undo last bubble                -> press Command-Z
John Smith tab bubble           -> insert, then move to the next field
next bubble                     -> move to the next field
previous field bubble           -> move to the previous field
clear field bubble              -> clear the focused field
name John email j@example.com form bubble
                                -> parse with LLM, then fill mapped fields or tab order
email j@example.com name John form bubble
                                -> fills by field labels when the app exposes them
name John country India form bubble
                                -> fills text fields and mapped dropdown controls
click submit bubble             -> click a visible control in the active app
select India from country computer bubble
                                -> choose a dropdown/combo option through Accessibility
scroll down computer bubble     -> scroll the active app
what does this mean ask bubble  -> answer in the bubble using selected/visible context
do it bubble                    -> run the suggested Ask follow-up action, with approvals
run daily standup bubble        -> replay a saved computer-use routine with live verification
make that shorter bubble        -> revise the last safe insert
replace Friday with Thursday bubble
                                -> locally patch the last safe insert when possible
make this warmer                -> rewrite selected text when text is selected
hello there polish bubble       -> polish, then insert
```

Hold the review modifier while releasing the push-to-talk shortcut to edit the
final transcript in the bubble before insertion. The review modifier is Option
unless Option is already part of your push-to-talk shortcut; in that case it is
Shift.

The push-to-talk and Ask shortcuts can be regular key chords or modifier-only
shortcuts such as Fn or right Command. Regular chords use the Carbon global
hotkey path; modifier-only shortcuts use a listen-only event-tap fallback.

Language can stay automatic or be pinned in Settings. English mode sends the
realtime language hint only; it does not use a realtime transcription prompt.
If the provider returns English words in Devanagari script, WhisperBubble
repairs the final transcript before insertion, Ask, or app-control routing.

Double-tap the shortcut to lock hands-free dictation. It stops on the next tap,
Escape, or the configured silence detector after speech has arrived. Double-tap
and hold opens dedicated Ask Mode, and Settings can assign a separate Ask
shortcut. Realtime transcription can keep a prewarmed websocket connection in
the background so the first press attaches faster.

The LLM settings let you choose Azure or Gemini, edit both model names, paste a
Gemini API key, and run a test request. Azure uses the same Codex proxy base as
realtime transcription. Gemini keys entered in the menu are stored in the macOS
Keychain; environment variables are used only as a fallback.

## Docs

- [Development](docs/DEVELOPMENT.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Dictation Workflows](docs/DICTATION_WORKFLOWS.md)
- [Testing Matrix](docs/TESTING.md)
- [Distribution](docs/DISTRIBUTION.md)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
