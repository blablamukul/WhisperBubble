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
- `Models/DictationCommand.swift` parses local command suffixes such as
  `enter bubble`, `copy bubble`, and `scratch that bubble`, using the
  configurable command word.
- `Models/AppDictationProfile.swift` maps common frontmost apps to lightweight
  rewrite style hints.
- `Services/LLMService.swift` runs optional rewrite passes through Azure OpenAI
  or Gemini.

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
          "delay": "low"
        },
        "turn_detection": null
      }
    }
  }
}
```

When the language setting is automatic, WhisperBubble omits the language hint.
Manual language choices add the corresponding language code to the transcription
object.

## Rewrite API

Raw dictation does not call a second model. Automatic mode stays raw unless the
spoken text or selected-text context implies a rewrite. Rewrite modes call the
selected LLM provider after transcription completes:

- Azure: `POST {base_url}/chat/completions` with the configured deployment name,
  defaulting to `gpt-5.4-nano`.
- Gemini: `POST /v1beta/models/{model}:generateContent`, defaulting to
  `gemini-3.1-flash-lite`.

Both providers are asked for JSON output matching:

```json
{
  "text": "final text to insert"
}
```

## UI Principles

- The bubble remains anchored near the focused input.
- Longer transcripts expand the bubble vertically from a compact one-line pill
  into a taller capsule preview, capped at four lines; width stays stable.
- Voice activity only animates the internal visualizer.
- Commands and rewrite states reuse the same bubble instead of opening modal UI.
- The bubble uses native `glassEffect` on macOS 26 and material fallback on
  earlier systems.
- On macOS 26, the bubble surface is only the system glass shape; custom
  opacity, highlight, stroke, and shadow layers are intentionally avoided.
