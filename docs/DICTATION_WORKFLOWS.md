# Dictation Workflows

This document explains the dictation behaviors that are not obvious from the UI.

## Intent Routing

All speech first becomes a realtime transcript. After the final transcript
arrives, `IntentRouter` runs an active hybrid route:

1. Capture cheap context: selected text, last insert, focused app, and focused
   role.
2. Capture Accessibility field/control snapshots only when the transcript looks
   form-like or computer-use-like.
3. Run deterministic command parsing first.
4. Call the lite LLM router only for context-supported ambiguous cases, such as
   selected-text rewrite instructions, visible-form instructions, and visible
   control instructions without an exact suffix.
5. Apply code-owned risk policy before execution.

The deterministic command parser still protects the fast path and routes exact
commands in this order:

1. Undo commands such as `undo last bubble`.
2. Form fill commands ending in `form bubble`.
3. Computer-use commands ending in `computer bubble`, `control bubble`,
   `action bubble`, `act bubble`, `agent bubble`, or simple command-word actions
   such as `click submit bubble`.
4. Local commands such as `enter bubble`, `copy bubble`, `next bubble`,
   `previous field bubble`, and `clear field bubble`.
5. Explicit rewrite suffixes such as `polish bubble`, `email bubble`,
   `bullets bubble`, and `selection bubble`.
6. Last-insert correction commands such as `make that shorter bubble`.
7. A fallback last-insert revision planner for otherwise unrecognized
   `... bubble` commands when a recent previous insert exists.
8. Raw insertion.

The command word defaults to `bubble` and is user-configurable. Correction
commands require the command word; a normal next dictation without the command
word should not revise the previous insert.

Literal dictation is intentionally favored when context is weak. For example,
`please type the words press enter in the note`, `click fraud is a serious
issue`, and `submit the final report by Friday` in a normal text field stay raw
insertion instead of turning into app control.

## Correction Loop

After WhisperBubble inserts text, it remembers that insert in memory with:

- the inserted text;
- the frontmost app context;
- the focused element frame when available;
- the insertion timestamp;
- the action used to insert it.

The remembered insert lasts for the current app run and is treated as safe for
replacement for roughly two minutes.

Example:

```text
Friday works for me
replace Friday with Thursday bubble
```

Simple replacement instructions are handled locally when possible. Semantic
instructions call the configured LLM:

```text
make that shorter bubble
make that warmer bubble
polish last one bubble
```

For commands ending in `bubble` that do not match a known command pattern,
WhisperBubble calls the last-insert revision planner with the previous insert
and the new command. The planner returns JSON:

```json
{
  "should_revise": true,
  "text": "replacement text"
}
```

If the planner says `should_revise: false`, WhisperBubble falls back to the
normal command behavior. This keeps unrelated or nonsensical phrases such as
`gum bubble` from blindly replacing the previous insert.

If the planner returns the same text for a forced correction command,
WhisperBubble treats that as a failed revision instead of re-pasting identical
text. The command log records `unchanged=true` for that case.

Before the LLM call, WhisperBubble sanitizes the revision instruction by
removing standalone command-word contamination and duplicated command fragments
that can appear in realtime transcripts. After the LLM returns, WhisperBubble
also removes a trailing command word from the replacement text as a final
guardrail.

When replacement is safe, WhisperBubble presses Command-Z and inserts the
revision. If the app or target looks unsafe, it copies the revision instead.

## Editable Bubble

The normal path auto-inserts when the push-to-talk key is released. Holding the
review modifier while releasing opens an editable bubble instead.

- If the push-to-talk shortcut does not include Option, the review modifier is
  Option.
- If the push-to-talk shortcut already includes Option, the review modifier is
  Shift.

Editable bubble shortcuts:

- Return: insert.
- Command-Return: insert and submit.
- Escape: cancel.
- Command-C with no selection: copy the full edited transcript.

The editable surface uses a keyable `NSPanel` and an AppKit `NSTextView` bridge
so it can receive keyboard focus while the main app remains menu-bar only.

## Form Fill

Form fill commands end with `form bubble` and always use the configured LLM.

Example:

```text
name John Smith email john@example.com company Acme notes called twice form bubble
```

Start-to-end flow:

1. WhisperBubble captures a compact Accessibility snapshot of the focused
   window. The scanner traverses deeper macOS Accessibility trees, follows
   children, contents, visible children, rows, and columns, and tracks whether a
   candidate came from an `AXWebArea`.
2. It extracts candidate form fields and controls: id, label/title/placeholder,
   nearby visible static text, role, value preview, frame, and whether `AXValue`
   is settable. This includes text inputs plus dropdowns, combo boxes,
   checkboxes, and radio buttons when the app exposes them.
3. It sends the whole raw transcript, command word, app context, and field
   descriptors to the LLM.
4. The LLM returns ordered assignments:

```json
{
  "fields": [
    { "field_id": 1, "label": "name", "value": "John Smith" },
    { "field_id": 2, "label": "email", "value": "john@example.com" }
  ]
}
```

5. WhisperBubble first tries the LLM-provided field ids. If the LLM returns
   `field_id: 0`, WhisperBubble also tries a deterministic local label match
   against the candidate's own label and nearby visible labels.
6. If every assignment maps confidently to a settable Accessibility field,
   WhisperBubble sets those fields directly. This is the path that supports
   jumbled dictation such as saying email before name.
7. If every assignment maps but some targets are dropdowns, combo boxes,
   checkboxes, or radio buttons, WhisperBubble uses the local computer-use
   executor: press/focus/select/type/check through Accessibility, then key or
   click fallbacks when needed.
8. If the mapping is incomplete, unsupported, or mixed, WhisperBubble falls back
   to tab-order fill only when a text field was focused when dictation began:
   paste a value, press Tab, paste the next value. If no text target was
   focused, it fails with a prompt to focus the first field or use visible field
   labels instead of guessing.

This means jumbled spoken fields work well when the target app exposes usable
Accessibility labels, nearby static labels, and settable text fields or controls.
If the app exposes a noisy or unlabeled tree, focus the first field and speak
values in the form's tab order.

For browser forms, page fields are preferred over browser toolbar fields. This
prevents Chrome's address/search bar from becoming the only candidate when the
webpage exposes real form fields through `AXWebArea`.

## Computer Use

Computer-use commands route speech to an Accessibility action planner instead
of inserting text. Examples:

```text
click submit bubble
select India from country computer bubble
scroll down computer bubble
press escape computer bubble
book a flight to Delhi next Friday agent bubble
```

Start-to-end flow:

1. WhisperBubble captures a broader Accessibility snapshot of the focused
   window. It includes text fields, combo boxes, buttons, pop-up buttons,
   checkboxes, radio buttons, links, menu items, rows, cells, sliders, frames,
   nearby labels, value previews, settable state, and supported AX actions.
2. Simple URL navigation commands such as `go to apple.com computer bubble`
   are handled locally by opening the URL directly. Other app-control commands
   enter the computer-use agent loop.
3. Each loop turn captures a full Accessibility tree, stable element ids for
   the loop, focused/window/app context, visible text, previous-action diff
   metadata, previous execution results, a stored screenshot, and generic
   `goal_state` constraints derived from the spoken instruction. The configured
   computer-use provider/model receives the observation and the screenshot as a
   native image part when it is small enough to inline. It returns JSON for one
   of: `actions`, `ask_user`, `done`, or `failed`.
4. Action turns support `click`, `double_click`, `focus`, `type`, `set_value`,
   `select`, `press_key`, `scroll`, `wait`, `drag`, `screenshot`, and
   `observe`. WhisperBubble executes actions locally, observes again, and
   continues until done, blocked, failed, approval is required, or max guards
   are reached.
5. High-risk actions such as submit, send, delete, purchase, pay, book, confirm,
   approve, credential entry, upload, or data sharing pause in an approval
   bubble before execution unless Computer Use Full Access is enabled.
6. WhisperBubble executes approved actions through Accessibility first:
   `AXPress`, `AXFocused`, `AXValue`, dropdown menu actions, and checkbox value
   checks. When an app does not expose a semantic action, it falls back to
   screenshot coordinates, center-clicking the control frame, pasteboard typing,
   Return, arrow keys, drags, or scroll events.
7. While the loop runs, the bubble shows the current stage, step count, access
   mode, current action preview, and goal summary.
8. When the loop finishes, simple action confirmations close quickly. Answer,
   lookup, score, summary, and table-like results stay open as a native result
   card with copy and dismiss controls. Rich answer cards are composed from the
   model's validated `display_spec` blocks, with fallback to a plain summary and
   key-value rows when no display spec is available.

Dropdown support is best when the target is an `AXComboBox`, `AXPopUpButton`,
or a web select that exposes its options through Accessibility. If options are
not exposed after opening, WhisperBubble falls back to typing/pasting the
requested option and pressing Return.

Computer-use loop traces are stored in:

```text
~/Library/Application Support/com.mukul.WhisperBubble/ComputerUseTraces
```

They include observation metadata, provider decisions, approval pauses,
execution results, and screenshot file paths. Observation traces omit screenshot
base64; provider traces may include native image parts. The provider protocol is
JSON and provider-neutral; an OpenAI-native computer-use adapter can be added
behind the same loop without moving observation, safety, approvals, or local
execution out of WhisperBubble.

The menu bar includes a separate computer-use provider health check. It sends a
small synthetic agent-turn request through the selected computer-use provider
and model, without executing any local app actions. Computer-use thinking is
provider-specific: OpenAI/Azure uses `reasoning.effort`, while Gemini uses
`thinkingConfig.thinkingLevel`.

See [Computer-Use Agent Loop](COMPUTER_USE_AGENT.md) for the full loop
contract, action schema, trace format, and non-visual verification commands.

Known limitations:

- Some browser pages, canvas views, and custom Electron surfaces expose only
  toolbar, address-bar, or generic group controls through AX. The loop can use
  attached screenshots and coordinates for those pages, but coordinate actions
  are less robust than semantic element ids.
- If a screenshot is too large to inline, the provider receives metadata and the
  stored trace path, but it cannot inspect that local file remotely.
- The app owns safety and execution. Models may propose submit/book/pay/send or
  delete actions, but the loop pauses for approval before executing them unless
  Computer Use Full Access is enabled.
- The OpenAI-native computer-use tool adapter is intentionally left as a future
  backend behind the same provider protocol.

Non-visual checks:

```bash
swift test --filter ComputerUseAgentLoopTests
swift test --filter ComputerUseLocalShortcutTests
swift test --filter LLMSettingsTests
swift test
```

For live failures, inspect traces without screenshots or browser automation:

```bash
ls -lt "$HOME/Library/Application Support/com.mukul.WhisperBubble/ComputerUseTraces" | head
ls -lt "$HOME/Library/Application Support/com.mukul.WhisperBubble/LLMTraces" | head
```

Provider decisions, execution results, and per-turn observations can be read
with `jq`; screenshots can be left on disk unless visual QA is explicitly
requested.

## Realtime Language Hints

Automatic language mode omits the language hint. Manual language selections are
sent to the realtime transcription session at:

```json
{
  "session": {
    "audio": {
      "input": {
        "transcription": {
          "language": "hi"
        }
      }
    }
  }
}
```

For English, WhisperBubble sends only `language: "en"` and intentionally does
not send a realtime transcription `prompt`, because the current
`gpt-realtime-whisper` proxy path rejects that parameter. If English speech is
still returned in Devanagari script, `TranscriptScriptRepair` repairs the final
transcript before command routing, insertion, Ask, or computer-use execution.

## Runtime Logs And Traces

WhisperBubble uses Apple's unified logging for high-signal command events. The
logs intentionally include character counts and routing outcomes. LLM trace
files are separate and intentionally include raw prompts and raw provider output
for debugging.

Useful live filters:

```bash
log stream --style compact --predicate 'subsystem == "com.mukul.WhisperBubble" && category == "Commands"'
log stream --style compact --predicate 'subsystem == "com.mukul.WhisperBubble" && category == "LLM"'
log stream --style compact --predicate 'subsystem == "com.mukul.WhisperBubble" && category == "Accessibility"'
```

Correction logs show whether local replacement or the LLM planner was used,
whether the planner declined a fallback instruction, and whether the returned
text was unchanged.

Accessibility logs show form snapshot counts: selected fields, raw fields,
nearby labels, visited AX nodes, max traversal depth, and whether the scan hit a
budget limit.

LLM logs show provider, operation, model, request byte count, HTTP status, trace
path, and response byte count. Trace JSON files live at:

```text
~/Library/Application Support/com.mukul.WhisperBubble/LLMTraces
```

Each trace records the stage (`request_started`, `response_received`, or
`request_failed`), the exact request payload sent to Azure/Gemini, and the raw
response body or error. Form logs show the number of Accessibility candidates,
the number of LLM assignments, how many assignments resolved to field ids, and
whether WhisperBubble used direct AX assignment or tab-order fallback.
