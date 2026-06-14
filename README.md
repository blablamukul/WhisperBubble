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
permission so it can detect the focused text field and paste the transcript into
other apps.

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
make this warmer                -> rewrite selected text when text is selected
hello there polish bubble       -> polish, then insert
```

The LLM settings let you choose Azure or Gemini, edit both model names, and run
a test request. Azure uses the same Codex proxy base as realtime transcription;
Gemini reads `GEMINI_API_KEY`, `GOOGLE_API_KEY`, or
`GOOGLE_GENERATIVE_AI_API_KEY` from the app environment.

## Docs

- [Development](docs/DEVELOPMENT.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Distribution](docs/DISTRIBUTION.md)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
