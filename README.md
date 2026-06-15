# WhisperBubble

WhisperBubble is a menu bar push-to-talk transcription app for macOS. Hold your
configured shortcut, speak, release, and the app streams 24 kHz PCM audio to the
local Codex OpenAI proxy using `gpt-realtime-whisper`. The final transcript is
pasted into the focused text field.

The app reads `~/.codex/config.toml` at launch and uses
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
./script/build_and_run.sh --verify
./script/build_and_run.sh install-run
./script/package_dmg.sh
```

## Permissions

macOS will ask for microphone permission. The app also needs Accessibility
permission so it can detect the focused target, paste dictated text, fill forms,
and perform explicit app-control commands in other apps.

The menu includes live checks for the proxy, microphone, Accessibility grant,
and current focused input target. It also includes a native Launch at Login
toggle.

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

The LLM settings let you choose Azure or Gemini, edit both model names, paste a
Gemini API key, and run a test request. Azure uses the same Codex proxy base as
realtime transcription. Gemini keys entered in the menu are stored in the macOS
Keychain; environment variables are used only as a fallback.

## Docs

- [Development](docs/DEVELOPMENT.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Dictation Workflows](docs/DICTATION_WORKFLOWS.md)
- [Distribution](docs/DISTRIBUTION.md)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
