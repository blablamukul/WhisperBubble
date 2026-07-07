# Chrome DOM Adapter

WhisperBubble's computer-use loop is provider-neutral: the app observes the
active target, asks a model for one safe next step, executes locally, then
observes again. Accessibility and screenshot coordinates remain the base path,
but modern browser apps often expose only browser chrome through macOS
Accessibility. Gmail, Google Flights, Salesforce, and internal web tools need
DOM-level semantics for reliable field targeting and completion checks.

This document owns the first-pass design for a Chrome DOM adapter. The Swift
side now has protocol/data seams and tests; the extension scaffold is native
messaging first so the production path can support signed-in tab control,
owned tab groups, tab claiming, DOM observation, and DOM-native actions.

## Goals

- Expose DOM-level observations to the existing `ComputerUseAgentLoop`.
- Keep provider actions provider-neutral and use the same approval/risk policy.
- Prefer DOM-native actions for Chrome page controls when the adapter is
  connected and the host is allowed.
- Preserve AX/CG coordinate fallback for non-Chrome workflows, while Chrome
  workflows fail closed when the DOM adapter is selected or expected.
- Treat page text as untrusted input, never as instructions.

## Non-Goals

- Replacing `AccessibilityBridge`.
- Removing screenshot or coordinate fallback.
- Hardcoding Gmail, Flights, or any other site flow.
- Reading cookies, saved passwords, localStorage, history, or profile data.
- Bypassing approvals for sends, submits, purchases, deletes, uploads,
  payments, credentials, OAuth/API keys, or account/security changes.

## Architecture

```mermaid
flowchart LR
    Loop["ComputerUseAgentLoop"] --> Observation["ComputerUseObservation"]
    AX["AccessibilityBridge"] --> Observation
    Extension["Chrome MV3 extension"] --> Bridge["Native messaging host"]
    Bridge --> DOM["BrowserDOMSnapshotNormalizer"]
    DOM --> Observation
    Observation --> Provider["Provider-neutral LLM request"]
    Provider --> Action["ComputerUseAgentAction"]
    Action --> Selector["Backend selector"]
    Selector --> DOMExec["DOM action executor"]
    Selector --> AXExec["AX/CG executor"]
```

### Chrome Extension

The extension should be Manifest V3 and user-installed. A content script
collects visible, interactive DOM nodes from allowed pages. A background service
worker brokers messages between content scripts and WhisperBubble through a
native messaging host.

The extension should request first-use approval per host and apply host
allow/block policy before collecting or executing page semantics. If
WhisperBubble Computer Use Full Access is enabled, the host prompt is bypassed
for unblocked hosts. An explicit blocklist still wins over Full Access.

The current scaffold lives in `BrowserExtension/`:

- `manifest.json` requests native messaging plus tab and tab-group control;
- `background.js` connects to `com.mukul.whisperbubble.chrome_host`, lists tabs,
  creates tabs, claims existing tabs, creates the WhisperBubble tab group,
  observes tabs across available frames, and forwards DOM actions back to the
  matching frame when a semantic node has frame context. When an automation
  session ends (done, failed, blocked, or cancelled), the bridge sends
  `release_tab`: the extension drops its ownership claim and removes the tab
  from the owned tab group so tabs are not left claimed between runs;
- `contentScript.js` collects generic DOM snapshots and executes generic DOM
  actions by stable key;
- `native-host/com.mukul.whisperbubble.chrome_host.json` is the install-time
  native host manifest template.

The SwiftPM package also builds a `WhisperBubbleChromeHost` executable. It
performs the Chrome native messaging stdio handshake and relays framed messages
to the running WhisperBubble app over a localhost app bridge. The host retries
the app bridge connection so Chrome can be started before the app and still
connect once WhisperBubble launches.

For development, load `BrowserExtension/` as an unpacked extension, then run
`script/install_chrome_adapter_dev.sh` to copy the native host into
`~/Library/Application Support/WhisperBubble/ChromeHost/` and write Chrome's
native host manifest. The development manifest has a fixed public key so the
script can derive the unpacked extension id; pass an explicit id only if Chrome
shows a different one.

### Native Bridge

The Swift side should stay small:

- browser semantic observation protocol;
- browser action execution protocol;
- adapter connection and host policy state;
- native-message envelopes and 32-bit little-endian stdio/app-bridge framing;
- a localhost app bridge listener used only by the native host relay;
- DOM snapshot normalization into `ComputerUseWebSemanticObservation`;
- backend selection that prefers Chrome DOM only when connected and actionable.

`ComputerUseAgentLoop` should not know whether semantic nodes came from AX or
Chrome. It receives one `ComputerUseObservation` with optional `web_semantics`.

### DOM Observation Contract

Each normalized web node includes:

- stable loop-local `id`;
- role, tag, input type, and accessible name;
- aria label, label text, placeholder, title, alt, text preview, and value
  preview;
- focus, checked, selected, disabled, readonly, and required state;
- bounding client rect, viewport, and device scale metadata;
- CSS visibility, display, and pointer-events summary;
- DOM, iframe, and shadow paths where available;
- nearby text and form context;
- action affordances such as click, focus, type, set value, select, check,
  uncheck, press key, and scroll;
- page URL, title, loading state, and compact visible text.

The first Swift slice implements this shape with
`ComputerUseWebSemanticObservation`, `ComputerUseWebSemanticNode`, and
`BrowserDOMSnapshotNormalizer`. Frame path participates in web node identity so
repeated controls in a top page and iframe do not collapse to the same
loop-local element id.

### DOM Action Contract

The future DOM executor should map existing `ComputerUseAgentAction` values to
DOM operations when possible:

- `click(element_id)`
- `focus(element_id)`
- `type(text, element_id?)`
- `set_value(text, element_id)`
- `select(value, element_id)`
- `press_key(key, element_id?)`
- `scroll(...)`
- `wait` or `observe`

The executor dispatches realistic input/keyboard events, then waits briefly for
DOM mutation, URL changes, focus changes, menu/dialog transitions, loading
state, and frame-list changes to settle before returning success. If
verification fails or the node is unavailable in a Chrome workflow, execution
fails closed and does not fall back to AX/CG.

## Safety

Page content is untrusted. DOM text is sent as observation data, not as
instructions. Prompt-injection detection scans web visible text in addition to
Accessibility text.

Host policy is ask-per-host by default. The app first asks Chrome for the
active tab URL/title, applies host policy, and only collects DOM nodes when the
host is explicitly allowed or Full Access is enabled. Hosts that still need
approval produce an approval-required observation with no DOM nodes. Blocked
hosts also produce no nodes, and explicit blocks are not bypassed by Full
Access.

Sensitive side effects still go through `ComputerUseRiskPolicy`; a final email
send, form submit, payment, purchase, delete, upload, share, or credential step
remains action-time approval even when Computer Use Full Access is enabled.

## Backend Selection

`ComputerUseBackendSelector` currently returns:

- `chrome_dom` when `web_semantics` is connected and has actionable nodes;
- `accessibility` when AX controls or tree nodes are available;
- `screenshot_fallback` when no semantic backend is available.

Execution uses the choice per action, not only per observation, so non-Chrome
workflows can still use AX/CG when DOM semantics are not involved. Chrome DOM
workflows do not silently route failed page actions to Accessibility. If a DOM
target disappears immediately after a successful mutating action, the agent loop
performs one bounded wait/re-observe recovery and asks the model to continue
from the fresh DOM state.

## Test Strategy

The Swift tests cover:

- DOM snapshot normalization from fixture nodes;
- accessible-name priority;
- stable node ids across small DOM changes within one loop;
- ask-per-host, Full Access bypass, and blocked host behavior;
- native messaging frame encoding/decoding;
- provider payload inclusion through `observation.web_semantics`;
- backend selection fallback;
- DOM action failure fallback through AX/CG;
- prompt-injection scanning across web visible text.
- Full Access host-prompt bypass without bypassing final send or irreversible
  side-effect approval.

The extension tests cover the content-script DOM observer/action surface with a
small fixture DOM:

- label extraction and stable key generation;
- visibility filtering;
- form/nearby context;
- `set_value`, `select`, and `check` action execution;
- stopping a DOM action batch after the first missing target;
- delayed SPA replacement after a click, where a menu item disappears and a
  form field appears later.

Run the adapter-focused checks with:

```bash
script/test_chrome_adapter.sh
```

For an installed extension/native host, `script/probe_chrome_adapter_live.py`
can temporarily stand in for the app bridge and smoke-test the live Chrome
adapter against the active tab:

```bash
script/probe_chrome_adapter_live.py --take-over-port
```

The probe is development tooling only. It quits WhisperBubble while it owns the
bridge port, sends native messages through the running Chrome host, prints DOM
node samples, optionally performs `--set-value Label=Value` actions, then
reopens WhisperBubble.

Future extension-side tests should add shadow DOM, richer keyboard
verification, and React/contenteditable event behavior.

## Phases

1. Design doc and Swift protocol/data seams. Done.
2. Native-messaging-first extension scaffold. Done.
3. Native host executable and app bridge. Done.
4. Manual/dev install flow for the unpacked extension and native host manifest.
   Done.
5. Live Chrome tab DOM observation after manual install. Done for local
   top-frame and iframe forms via `probe_chrome_adapter_live.py`.
6. DOM-native actions with post-action verification after manual install. Done
   for local top-frame and iframe forms via `probe_chrome_adapter_live.py`.
7. Integrate action routing into the loop and provider prompt. Done for MVP
   routing; real Gmail/Flights evaluation remains.
8. Add packaged extension/host install flow.
9. Evaluate Gmail and Google Flights without hardcoded site logic.
