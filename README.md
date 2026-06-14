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

## Docs

- [Development](docs/DEVELOPMENT.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Distribution](docs/DISTRIBUTION.md)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
