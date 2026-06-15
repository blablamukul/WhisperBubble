# Architecture

WhisperBubble is intentionally small and native.

## Runtime Shape

- `App/WhisperBubbleApp.swift` owns the menu bar scene, app delegate, hotkey
  registration, and app lifetime hooks.
- `Views/MenuView.swift` renders settings, status checks, shortcut recording,
  Launch at Login, and glass tuning.
- `Views/BubbleView.swift` renders the floating Liquid Glass dictation bubble.
- `Views/EditableTranscriptView.swift` bridges an AppKit `NSTextView` into the
  bubble for release-with-review editing before insertion.
- `Services/BubbleWindowController.swift` owns the borderless floating window
  and positions it near the focused input.
- `Services/AudioCaptureService.swift` captures microphone audio and converts it
  to 24 kHz mono PCM.
- `Services/RealtimeWhisperClient.swift` streams audio to the realtime
  transcription websocket.
- `Services/AccessibilityBridge.swift` reads the focused element and pastes the
  final transcript. It also builds compact Accessibility snapshots for form
  filling, associates nearby visible labels with input fields, and can set
  mapped text fields directly when the target app supports settable AX values.
  Computer-use commands reuse the same bridge with a broader control snapshot
  and execute local AX actions such as press, focus, value-setting, dropdown
  selection, key presses, scrolling, and click fallbacks.
- `Services/LLMDebugTraceStore.swift` writes request/response traces for LLM
  operations under the app support directory so prompt inputs and raw provider
  outputs can be inspected after a run.
- `Services/KeychainSecretStore.swift` stores local provider secrets such as the
  Gemini API key in the macOS Keychain.
- `Models/DictationCommand.swift` parses local command suffixes such as
  `enter bubble`, `copy bubble`, and `scratch that bubble`, using the
  configurable command word. It also marks potential last-insert correction and
  form-fill commands for the model layer.
- `Models/AppDictationProfile.swift` maps common frontmost apps to lightweight
  rewrite style hints.
- `Services/LLMService.swift` runs optional rewrite passes through Azure OpenAI
  or Gemini. It also owns structured JSON planners for last-insert correction
  form fill, and computer-use actions.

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
  `gemini-3.1-flash-lite`. The Gemini API key can be entered in the menu bar
  settings and is stored in the macOS Keychain; environment variables are used
  only as a fallback.

Both providers are asked for JSON output matching:

```json
{
  "text": "final text to insert"
}
```

Last-insert correction and `form bubble` use separate JSON contracts:

- correction returns `should_revise` and replacement `text`;
- form fill returns an ordered `fields` array with `field_id`, `label`, and
  `value`.
- computer use returns a `steps` array with `action`, `control_id`, `label`,
  `value`, `key`, and `direction`.

Correction requires the command word or a fallback `... bubble` command.
Revision instructions are sanitized before the LLM call to remove duplicated
command fragments and voice-control words, and the final model output is guarded
against a trailing command word.

Form fill always calls the configured LLM with the raw transcript and a compact
Accessibility field/control snapshot. The snapshot includes descriptors plus
nearby static text labels so jumbled dictation can map values to fields instead
of relying on tab order. It includes text inputs, dropdowns, combo boxes,
checkboxes, and radio buttons when exposed. The Accessibility scanner is
web-aware: it traverses deeper app trees, follows visible children, rows, and
columns, records whether a field came from an `AXWebArea`, and prefers page
fields over browser toolbar fields such as Chrome's address/search bar. Mapped
non-settable form controls use the same local action executor as computer-use
commands before the older tab-order fallback.

Computer-use commands end with `computer bubble`, `control bubble`, or
`action bubble`; simple action verbs ending in the command word, such as
`click submit bubble`, are also routed to app control. The action snapshot
includes fields plus controls such as buttons, pop-ups, checkboxes, radio
buttons, links, menu items, rows, cells, and sliders. The planner emits a short
sequence of semantic actions. Execution prefers AX actions and values first,
then falls back to center-clicks, pasteboard typing, Return/key events, and
scroll events when the target app does not expose a richer Accessibility API.

LLM traces are written to:

```text
~/Library/Application Support/com.mukul.WhisperBubble/LLMTraces
```

Each trace includes the exact API request payload, the Markdown-rendered user
message, and either the raw provider response body or the thrown request error.

See [Dictation Workflows](DICTATION_WORKFLOWS.md) for command routing details.

## UI Principles

- The bubble remains anchored near the focused input.
- Longer transcripts expand the bubble vertically from a compact one-line pill
  into a taller capsule preview, capped at four lines; width stays stable.
- Voice activity only animates the internal visualizer.
- Commands and rewrite states reuse the same bubble instead of opening modal UI.
- Holding the review modifier on release turns the bubble into an editable
  `NSTextView` review panel before insertion.
- The bubble uses native `glassEffect` on macOS 26 and material fallback on
  earlier systems.
- On macOS 26, the bubble surface is only the system glass shape; custom
  opacity, highlight, stroke, and shadow layers are intentionally avoided.
