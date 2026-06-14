# Architecture

WhisperBubble is intentionally small and native.

## Runtime Shape

- `App/WhisperBubbleApp.swift` owns the menu bar scene, app delegate, hotkey
  registration, and app lifetime hooks.
- `Views/MenuView.swift` renders settings, status checks, shortcut recording,
  Launch at Login, and glass tuning.
- `Views/BubbleView.swift` renders the floating Liquid Glass dictation bubble.
- `Services/BubbleWindowController.swift` owns the borderless floating window
  and positions it near the focused input.
- `Services/AudioCaptureService.swift` captures microphone audio and converts it
  to 24 kHz mono PCM.
- `Services/RealtimeWhisperClient.swift` streams audio to the realtime
  transcription websocket.
- `Services/AccessibilityBridge.swift` reads the focused element and pastes the
  final transcript.

## Realtime API

The Codex proxy URL is derived from `~/.codex/config.toml`. For the local proxy
the websocket URL becomes:

```text
ws://127.0.0.1:37373/openai/v1/realtime?api-version=2025-04-01-preview&intent=transcription
```

The session update uses:

```json
{
  "type": "session.update",
  "session": {
    "type": "transcription",
    "audio": {
      "input": {
        "format": { "type": "audio/pcm", "rate": 24000 },
        "transcription": {
          "model": "gpt-realtime-whisper",
          "language": "en",
          "delay": "low"
        },
        "turn_detection": null
      }
    }
  }
}
```

## UI Principles

- The bubble remains anchored near the focused input.
- Voice activity only animates the internal visualizer.
- The bubble uses native `glassEffect` on macOS 26 and material fallback on
  earlier systems.
- At 100 percent glass, the custom material backing is removed and only the
  native glass surface remains.
