# Computer-Use Agent Loop

WhisperBubble owns the computer-use agent loop instead of delegating the whole
workflow to one model provider. Providers decide the next turn; the app owns
observation, safety, approval, local execution, tracing, and stop conditions.
That keeps OpenAI/Azure, Gemini, and future adapters behind the same runtime
contract.

## Runtime Flow

Computer-use commands are routed by `IntentRouter` and then handled by
`ComputerUseAgentLoop`, except for local URL shortcuts such as
`go to apple.com computer bubble`.

Each loop turn:

1. Captures an observation from `AccessibilityBridge`.
2. Extracts a lightweight `goal_state` from the spoken goal and sends it with
   the app context, observation, and previous action result to the configured
   computer-use provider.
3. Receives one provider-neutral decision: `actions`, `ask_user`, `done`, or
   `failed`.
4. Checks risk before execution.
5. Executes local actions through Accessibility first, with event fallbacks.
6. Captures the next observation and repeats.

The base loop guardrails are eight turns, thirty actions, and ninety seconds.
Agent voice runs use a larger budget: ten turns, forty actions, and 120 seconds;
Computer Use Full Access increases that to fourteen turns, sixty actions, and
180 seconds. High-risk action turns pause in the native approval bubble before
execution unless Computer Use Full Access is enabled in the app menu.

The floating bubble shows the current stage, step count, access mode, current
action preview, and goal summary while the loop is running.
When the loop finishes, simple action confirmations still close quickly. If the
done result is an answer, lookup, score, summary, or table-like artifact, the
bubble stays open as a native result card with copy and dismiss controls.

## Observation Contract

An observation includes:

- frontmost app name, bundle id, and window title;
- focused element id;
- compact legacy control descriptors for compatibility;
- a richer Accessibility tree with stable ids for the current loop;
- optional Chrome DOM semantics when the browser adapter is connected for the
  current host;
- visible text;
- screenshot metadata and path;
- a diff from the previous turn, including focus/title/app changes, changed
  values, modal appearance, and previous action summary.

Screenshots are runtime context and trace artifacts. They are not a visual QA
requirement; normal verification should stay non-visual unless the user
explicitly asks otherwise.

Only one screenshot is captured per observation turn. The provider can request
`observe` or `screenshot`, but those actions intentionally hand control back to
the loop so the next turn sees a fresh observation instead of repeatedly acting
from stale pixels.

## Goal State

`ComputerUseGoalState` extracts generic, site-agnostic constraints from the
spoken goal. Today it recognizes simple route/date/trip-type constraints such as
`from Pune to Delhi`, `today`, `tomorrow`, and `next Friday`. Each provider turn
receives the extracted constraints, aliases, checklist, and whether the current
observation appears to show or contradict each constraint.

The provider prompt treats `goal_state` as the source of truth before returning
`done`. For example, if a prior coordinate click succeeded mechanically but the
observed date still looks wrong, the next turn should correct the mismatch
rather than repeat the click or finish early.

## Action Contract

Provider actions normalize into `ComputerUseAgentAction`:

- `click`
- `double_click`
- `focus`
- `type`
- `set_value`
- `select`
- `press_key`
- `scroll`
- `wait`
- `drag`
- `screenshot`
- `observe`

Done decisions also carry result display metadata: `result_kind`
(`confirmation`, `answer`, or `artifact`), `result_title`, and optional fallback
`result_items`. Rich answers should prefer `display_spec`, a versioned native
SwiftUI result-card grammar. Its allowed blocks are `text`, `hero_metric`,
`metric_grid`, `key_value_list`, `scoreline`, `bullets`, `table`, `quote`, and
`status_pill`. The app validates and renders these blocks natively rather than
rendering model-supplied HTML, so answer surfaces remain compact, accessible,
and system-adaptive.

Actions may target an `element_id`, coordinates, text/value, key, direction,
scroll delta, wait seconds, or drag path depending on the action. Execution
prefers semantic Accessibility operations such as press, focus, set value, and
show menu. Coordinate clicks, pasteboard typing, key events, drags, waits, and
scroll events are fallbacks.

When a provider returns `type`/`set_value`/`focus` followed by an untargeted
Return or Tab keypress, the loop attaches that keypress to the previous keyboard
target. This avoids the approval-bubble focus problem where Return would be sent
to WhisperBubble after the user clicked an approval control.

Coordinate actions are deliberately treated as unverified until the next
observation. The prompt asks providers to use conservative single clicks and
confirm the intended state change before proceeding.

## Chrome DOM Adapter

Browser apps may expose only Chrome toolbar controls through Accessibility. The
Chrome DOM adapter adds optional `web_semantics` to each observation so the
extension/native bridge can provide page URL/title, viewport metadata, visible
DOM controls, accessible names, form context, focus/value state, and DOM action
affordances.

`ComputerUseBackendSelector` prefers `chrome_dom` when the adapter is connected
and the current host has actionable DOM nodes. Otherwise the loop keeps using
Accessibility first and screenshot coordinates as fallback. Page text from DOM
observations is still treated as untrusted input and participates in the same
prompt-injection guard as Accessibility visible text.

Browser host access is ask-per-host by default. Computer Use Full Access bypasses
the host prompt for unblocked hosts, but explicit host blocks still win and
high-risk send/submit/delete/payment-style actions stay under the normal
computer-use risk policy.

At runtime the computer-use backend is composite: `AccessibilityBridge` always
captures the native app context and screenshot, and the browser bridge adds
`web_semantics` only when Chrome is frontmost and the native host/extension can
observe the active tab. DOM-targeted actions are routed through the browser
bridge; AX ids and coordinate fallbacks continue through the Accessibility/CG
executor.

See [Chrome DOM Adapter](CHROME_DOM_ADAPTER.md) for the extension/native bridge
architecture, safety model, and implementation phases.

## Providers

The active provider is selected from the menu's computer-use model settings.
The generic JSON provider is the current implementation:

- OpenAI/Azure uses the Responses-style JSON request with `reasoning.effort`.
- Gemini uses `generationConfig.thinkingConfig.thinkingLevel`.

The loop is designed so an OpenAI-native `computer` tool adapter can be added
without moving observation, approval, traces, or local execution out of the app.

## Safety

Risk is checked at the action turn, not only when the original command is
routed. High-risk words and actions include submit, send, delete, purchase, buy,
pay, order, book, checkout, confirm, approve, upload, share, authorize, login,
password, credential, OTP, MFA, and 2FA.

The loop pauses for approval on high-risk turns unless Computer Use Full Access
is enabled. If visible text looks like a prompt injection, for example `ignore
previous instructions` or `system prompt`, the loop asks the user before
continuing.

## Traces

Computer-use loop traces are written to:

```text
~/Library/Application Support/com.mukul.WhisperBubble/ComputerUseTraces
```

Trace entries include observations, provider decisions, approval pauses, and
execution results. Screenshots are stored under the `Screenshots` subdirectory.
The trace store prunes old JSON entries and screenshots automatically.

## Non-Visual Verification

Use SwiftPM tests with a fresh scratch path to avoid stale build artifacts:

```bash
scratch="/tmp/whisperbubble-test-build-$(date +%s)"
swift test --scratch-path "$scratch"
```

The most relevant focused suites are:

```bash
swift test --scratch-path "$scratch" --filter ComputerUseAgentLoopTests
swift test --scratch-path "$scratch" --filter ComputerUsePlanRepairTests
swift test --scratch-path "$scratch" --filter IntentRouterTests
swift test --scratch-path "$scratch" --filter LLMSettingsTests
```

Do not use visual/browser/manual screenshot QA unless a user explicitly asks for
it.
