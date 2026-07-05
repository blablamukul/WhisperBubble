# Architecture

WhisperBubble is intentionally small and native.

## Runtime Shape

- `App/WhisperBubbleApp.swift` owns the menu bar scene, app delegate, hotkey
  registration, and app lifetime hooks.
- `Views/MenuView.swift` renders the slim menu-bar popover: aggregate health,
  targeted Fix action, quick mode/language, Full Access, History, Tutorial,
  Settings, and Quit.
- `Views/SettingsView.swift` owns the native Settings scene for general,
  dictation, provider, computer-use, personalization, metrics, and advanced
  preferences.
- `Views/HistoryView.swift` renders the standard dictation history window.
- `Views/TutorialView.swift` renders the first-run/tutorial walkthrough in a
  small standalone window hosted by `Services/TutorialWindowController.swift`.
- `Views/BubbleView.swift` renders the floating Liquid Glass dictation bubble.
- `Views/EditableTranscriptView.swift` bridges an AppKit `NSTextView` into the
  bubble for release-with-review editing before insertion.
- `Services/GlobalHotKey.swift` registers regular global key chords through
  Carbon and modifier-only shortcuts such as Fn or right Command through a
  listen-only `CGEventTap`. `Services/ShortcutRecorder.swift` records both
  key-down chords and modifier-only `flagsChanged` shortcuts.
- `Services/BubbleWindowController.swift` owns the borderless floating window
  and positions it near the focused input.
- `Services/AudioCaptureService.swift` captures microphone audio and converts it
  to 24 kHz mono PCM.
- `Services/RealtimeSessionCoordinator.swift` implements the PRD-facing
  `DictationSession` abstraction held by `WhisperBubbleModel.currentSession`.
  It owns the push-to-talk realtime session lifecycle: audio capture, buffered
  attach, one retry, offline fallback, completion fallback timers, hands-free
  silence, cancellation, and prewarm keepalive.
- `Services/RealtimeWhisperClient.swift` streams audio to the realtime
  transcription websocket. The coordinator can keep a prewarmed client alive
  with websocket pings and attach the first push-to-talk audio buffer to it
  when the config/language identity still matches.
- `Services/FallbackTranscriptionService.swift` runs on-device speech
  recognition when realtime cannot produce a final transcript.
- `Services/InsertionService.swift` is the model-facing insertion seam over the
  Accessibility bridge's tiered AX-value and pasteboard strategies.
- `Services/FormFillResolver.swift` maps LLM form-fill assignments to visible
  field candidates with pure label scoring before the Accessibility bridge
  applies values/actions.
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
- `Services/ComputerUseRoutineStore.swift` persists saved computer-use
  routines locally. Routines store the original goal, app context, compact
  successful trace, and successful turn count.
- `Services/ComputerUseCoordinator.swift` owns computer-use orchestration that
  used to live in the model: browser/AX backend setup, routine replay, loop
  status events, approval pauses, result-card persistence, and saved-routine
  drafts. `WhisperBubbleModel` remains the SwiftUI-facing state facade.
- `Services/DictationCompletionCoordinator.swift` owns post-transcription
  routing, rewrite/revision, form fill, editable review acceptance, insert
  history, and late full-transcript replacement. The model's coordinator
  conformance glue lives in `Models/WhisperBubbleModel+Coordinators.swift`;
  settings and history facade methods live in
  `Models/WhisperBubbleModel+Settings.swift`.
- `Services/KeychainSecretStore.swift` stores local provider secrets such as the
  Gemini API key in the macOS Keychain.
- `Models/DictationCommand.swift` parses local command suffixes such as
  `enter bubble`, `copy bubble`, and `scratch that bubble`, using the
  configurable command word. It also marks potential last-insert correction and
  form-fill commands for the model layer.
- `Models/AppDictationProfile.swift` maps common frontmost apps to lightweight
  rewrite style hints.
- `Services/LLMService.swift` is the small facade for optional rewrite passes,
  intent routing, Ask Mode answers, last-insert correction, form fill, goal
  extraction, and computer-use agent turns. `Services/LLMProviderClients.swift`
  owns the provider-specific Azure/OpenAI and Gemini payload builders, prompt
  contracts, streaming handlers, and response decoding.
  `Services/ChatCompletionTransport.swift` contains the shared Azure
  chat-completions and Gemini generate-content transport seam for auth, request
  shape, retry/trace execution, and response extraction. `Models/AskModels.swift`
  contains the Ask request/response contracts and prompt builder used by both
  streaming and enrichment calls.
- `Services/DictationHistoryStore.swift` persists the last 50 dictation
  outcomes locally when history is enabled. Secure-input captures are skipped.
- `Services/MetricsStore.swift` stores local-only counters and histograms under
  Application Support.
- `Models/IntentRouter.swift` runs the active hybrid router. It keeps
  deterministic command parsing as the first gate, calls a lite LLM only for
  context-supported ambiguous cases, and applies code-owned risk policy before
  actions are executed. Leading computer-use verbs only go to the LLM when the
  spoken object token-matches visible controls.
- `Services/ComputerUseAgentLoop.swift` is the provider-neutral computer-use
  loop. It owns observe/plan/act turn limits, action normalization, approval
  pauses, provider JSON decoding, trace writes, and the adapter seam for future
  OpenAI-native computer-use or other provider backends. The loop observes
  through `AccessibilityBridge`, asks the configured provider for one turn, and
  executes local AX actions before observing again. Observation and execution
  stay app-owned even when the model provider changes.

## Realtime API

The Codex proxy URL is derived from `~/.codex/config.toml`. The config provider
caches the parsed value by file modification time, then refreshes during health
checks and before each dictation so live edits apply without an app restart. For
the local proxy the websocket URL becomes:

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
object. WhisperBubble does not send a realtime transcription `prompt` parameter:
the current realtime model/proxy path rejects it. English script enforcement is
therefore handled after the final transcript by `TranscriptScriptRepair`, before
the text is routed to insertion, rewrite, Ask, or computer-use flows.

## Rewrite API

Raw dictation does not call a second model. Automatic mode stays raw unless the
spoken text or selected-text context implies a rewrite. Rewrite modes call the
selected LLM provider after transcription completes:

- Azure/OpenAI: `POST {base_url}/chat/completions` with the configured
  deployment name, defaulting to `gpt-5.4-nano` for general rewrite/routing.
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

- intent routing returns `intent`, `content_text`, `instruction`,
  `after_insert`, `local_action`, `risk`, `requires_confirmation`,
  `confidence`, and `reason`;
- correction returns `should_revise` and replacement `text`;
- form fill returns an ordered `fields` array with `field_id`, `label`, and
  `value`.
- computer-use agent turns return `status` (`actions`, `ask_user`, `done`, or
  `failed`) plus a provider-neutral `actions` array. Done turns can also return
  result display metadata (`result_kind`, `result_title`, `result_items`, and
  `display_spec`) so informational tasks can stay visible in a native result
  card. `display_spec` is a versioned SwiftUI block grammar, not HTML; supported
  blocks include text, hero metrics, metric grids, key-value lists, scorelines,
  bullets, tables, quotes, and status pills. Actions support semantic
  `element_id` targets, optional coordinates, keys, scrolling, waits, drags,
  screenshot/observe requests, and text/value fields.

Computer use has its own provider, model, and thinking settings. The default
OpenAI/Azure computer-use model is `gpt-5.5` and the agent loop uses the
Responses-style request shape with `reasoning.effort`, `input_text`, and
`input_image` parts. Gemini defaults to `gemini-3.5-flash` and sends
`generationConfig.thinkingConfig.thinkingLevel` with screenshot bytes in an
`inlineData` part. The provider text prompt includes screenshot metadata but
does not inline screenshot base64. Saved Gemini computer-use model values from
the 2.x series are ignored and replaced with the current default. The rest of
the LLM features continue to use the general rewrite/router provider and model
settings.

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
`action bubble`, `act bubble`, or `agent bubble`; simple action verbs ending
in the command word, such as `click submit bubble`, are also routed to app
control. Simple URL navigation requests are handled by a local shortcut before
the agent loop so they do not fail after opening a browser tab.
Saved routines are invoked with `run <routine name> bubble` or
`routine <routine name> bubble`. Replay injects the saved successful trace as
`routine_prior` in the provider request, but the loop still observes the
current app, verifies each turn, and applies the same approval policy.

`ComputerUseCoordinator` runs the loop:

1. capture observation: full Accessibility tree, filtered executable controls,
   focused/window/app context, visible text, diff metadata, previous action
   result, and screenshot;
2. derive a lightweight `goal_state` with generic constraints such as route and
   relative date, then send one provider turn through the generic JSON adapter;
3. execute returned actions locally;
4. observe again until `done`, `ask_user`, `failed`, approval, cancellation,
   max turns, max actions, or timeout.

The provider emits only the next turn. Execution prefers AX actions and values
first, then falls back to coordinates, pasteboard typing, Return/key events,
drags, and scroll events when the target app does not expose a richer
Accessibility API. When AX exposes only browser chrome, the attached screenshot
lets the provider choose coordinate actions against visible page UI, still
under the same local executor and risk checks.

High-risk computer-use actions such as submit, send, delete, purchase, pay, or
book show an interactive approval state in the same native floating bubble
before execution unless Computer Use Full Access is enabled. The final
high-risk decision is based on resolved target labels/roles when available, with
wordlist hints only for unresolved actions. The floating bubble remains clear
Liquid Glass on macOS 26 via the `NSGlassEffectView` host;
approval and review modes only make the same panel interactive. While the
agent loop runs, the bubble shows the stage, step count, access mode, current
action, and goal summary so the user can see what the loop is doing. Successful
agent completions use the shared result-card surface so they can be copied,
dismissed, or saved as routines.

Ask Mode has three entry points: explicit `ask bubble` / `question bubble`
suffixes, double-tap-and-hold on the push-to-talk shortcut, and an optional
dedicated shortcut configured in Settings. Ask requests include the
frontmost app, window title, selected text, capped visible text, and an
in-memory Q/A thread while the answer card remains open. Ask streams a plain
text answer into the result card first, then runs a structured enrichment pass
for optional suggested action and `display_spec`. Mid-stream failures keep any
partial answer visible with a non-fatal status item. Suggested actions from
answers route into the existing computer-use path and keep the same approval
policy. Plain interrogative utterances in focused text fields still insert;
interrogative utterances outside editable text fields can route to Ask.

LLM traces are written to:

```text
~/Library/Application Support/com.mukul.WhisperBubble/LLMTraces
```

Each trace includes the exact API request payload, the Markdown-rendered user
message, and either the raw provider response body or the thrown request error.

Computer-use loop traces are written to:

```text
~/Library/Application Support/com.mukul.WhisperBubble/ComputerUseTraces
```

Those traces record per-turn observations, provider decisions, approval pauses,
execution results, and screenshot file paths. Screenshots are stored separately
under the trace directory. Provider request traces may include image data URLs
or inline image parts; observation traces omit screenshot base64.

Known computer-use limitations:

- web apps can expose only browser chrome through Accessibility; Chrome page
  controls use the DOM adapter when the extension/native host is connected and
  host policy allows it, otherwise the loop may still need screenshot-coordinate
  actions;
- canvas-heavy and custom Electron views may have the same limitation unless a
  future app-specific or browser/DOM adapter supplies richer semantics;
- screenshots are only attached to providers when they fit the inline image
  budget;
- irreversible actions still require user approval by default, so
  booking/payment flows should pause before final confirmation unless Computer
  Use Full Access is enabled;
- the OpenAI-native computer-use tool backend is not implemented yet, but the
  provider protocol keeps that adapter boundary open.

See [Dictation Workflows](DICTATION_WORKFLOWS.md) for command routing details.
See [Computer-Use Agent Loop](COMPUTER_USE_AGENT.md) for the provider-neutral
loop contract, action schema, safety policy, traces, and non-visual test
guidance.
See [Chrome DOM Adapter](CHROME_DOM_ADAPTER.md) for the browser semantics PRD,
extension architecture, and phased implementation plan.

## UI Principles

- The bubble remains anchored near the focused input.
- Longer transcripts expand the bubble vertically from a compact one-line pill
  into a taller capsule preview, capped at four lines; width stays stable.
- Voice activity only animates the internal visualizer.
- Commands and rewrite states reuse the same bubble instead of opening modal UI.
- Holding the review modifier on release turns the bubble into an editable
  `NSTextView` review panel before insertion.
- The bubble uses a window-level `NSGlassEffectView` on macOS 26 and material
  fallback on earlier systems. SwiftUI `.glassEffect` is intentionally not used
  inside the borderless bubble window. When Reduce Transparency is enabled,
  the controller removes the window-level glass surface and lets the SwiftUI
  bubble draw an opaque rounded system-background fallback.
- While listening, a small command feedback pill appears when the current
  transcript ends with a recognized command suffix.
- Hands-free dictation shows a lock glyph and stops on a tap, Escape, or the
  configurable silence detector after transcript deltas have arrived.
- On macOS 26, the bubble surface is only the system glass shape; custom
  opacity, highlight, stroke, and shadow layers are intentionally avoided.
  Interactive bubble buttons use system glass button styles where available,
  with bordered fallbacks on earlier macOS versions.
