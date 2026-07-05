# Troubleshooting

## Menu Says Proxy Offline

Make sure the Codex proxy is running and reachable at:

```text
http://127.0.0.1:37373/openai/v1
```

The app checks the host and port only. If the proxy is reachable but
transcription fails, run:

```bash
./script/probe_realtime.mjs
```

## Always Uses Offline Transcription After Install

First verify the local proxy is actually reachable at:

```text
http://127.0.0.1:37373/openai/v1
```

Then confirm `~/.codex/config.toml` still points WhisperBubble at that proxy,
either through `experimental_realtime_ws_base_url` or the selected provider's
`base_url`. The app reloads this file during health checks and before each
dictation, so a corrected config should not require reinstalling the app.

If the proxy is reachable but realtime still falls back to offline
transcription, inspect the recent app logs:

```bash
/usr/bin/log show --style compact --last 5m --predicate 'process == "WhisperBubble"' | rg 'Realtime|realtime|fallback|offline|unsupported|prompt|Unknown parameter'
```

The realtime session payload must not include an unsupported transcription
`prompt` parameter. WhisperBubble handles English/Devanagari cleanup after the
final transcript instead. After changing local source, reinstall the current app
bundle with:

```bash
./script/build_and_run.sh install-run
```

## Accessibility Looks Granted But App Complains

macOS permissions are tied to the signed app identity and bundle path. During
development, prefer launching from the staged or installed `.app`, not the raw
SwiftPM executable.

If the grant gets stale:

1. Quit WhisperBubble.
2. Remove WhisperBubble from System Settings > Privacy & Security >
   Accessibility.
3. Launch `/Applications/WhisperBubble.app`.
4. Add WhisperBubble back to Accessibility.

## Mic Permission Is Missing

Open System Settings > Privacy & Security > Microphone and enable
WhisperBubble. If it does not appear, launch the app once from the `.app`
bundle and use the menu's Refresh button.

## Launch At Login Says Install First

Install the app into `/Applications`, then toggle Launch at Login again:

```bash
./script/build_and_run.sh install-run
```

## Dictation Works But Text Does Not Insert

Make sure the focused target is a real input field and Accessibility permission
is allowed. The menu's Focus row should show `Detected`.

## Rewrite Or Test LLM Fails

For Azure, make sure the Codex proxy is running and that the configured model
name matches a deployed Azure model. The default rewrite deployment is:

```text
gpt-5.4-nano
```

For Gemini, select the Gemini provider in the menu and paste the key into the
Gemini API Key field. WhisperBubble stores this key in the macOS Keychain. If no
menu key is set, it falls back to one of these environment variables:

```text
GEMINI_API_KEY
GOOGLE_API_KEY
GOOGLE_GENERATIVE_AI_API_KEY
```

## Correction Says Revising But Text Is Unchanged

Correction commands use either local replacement or the configured LLM. To see
which path ran, stream command logs:

```bash
log stream --style compact --predicate 'subsystem == "com.mukul.WhisperBubble" && category == "Commands"'
log stream --style compact --predicate 'subsystem == "com.mukul.WhisperBubble" && category == "LLM"'
```

Look for:

- `Last insert revision used local replacement`
- `Last insert revision calling LLM`
- `Last insert revision LLM returned ... unchanged=true`
- `Last insert revision planner declined fallback instruction`
- `Last insert revision returned unchanged text`

If the app logs `calling LLM` and `unchanged=true`, the model returned the same
text. WhisperBubble treats that as a failed forced revision instead of replacing
text with an identical result. Tighten the spoken instruction, for example `make
the previous sentence under eight words bubble`, or inspect the configured model
in the menu.

## Form Fill Uses Tab Order Instead Of Labels

`form bubble` asks the LLM to map the raw transcript to visible Accessibility
fields. Direct mapped fill works when every returned field maps to a settable AX
text field. Mapped dropdowns, combo boxes, checkboxes, and radio buttons use the
local computer-use executor before tab-order fallback. WhisperBubble sends the
LLM each field's own Accessibility label and nearby visible static labels, then
runs a deterministic local label match for any returned `field_id: 0`. Browser
page fields exposed through `AXWebArea` are preferred over browser toolbar
fields such as Chrome's address/search bar. Otherwise WhisperBubble falls back
to tab-order fill.

Use command logs to see the path:

```bash
log stream --style compact --predicate 'subsystem == "com.mukul.WhisperBubble" && category == "Commands"'
log stream --style compact --predicate 'subsystem == "com.mukul.WhisperBubble" && category == "Accessibility"'
log stream --style compact --predicate 'subsystem == "com.mukul.WhisperBubble" && category == "ComputerUseAgent"'
```

If you see `Form fill fell back to tab order`, the target app probably exposed
missing labels, non-settable fields, duplicate-looking labels, or an incomplete
Accessibility tree. The Accessibility log line `Form AX snapshot ...` shows how
many fields and labels were found and whether traversal hit a limit. The exact
field descriptors sent to the LLM are in the newest trace file under:

```text
~/Library/Application Support/com.mukul.WhisperBubble/LLMTraces
```

If the trace only shows browser chrome instead of page fields, focus the first
field and try again. If the app still does not expose page fields, speak values
in tab order for that app.

## Computer Use Does Not Click Or Select The Right Control

Computer-use commands such as `click submit bubble` and
`select India from country computer bubble` use the same Accessibility grant,
but they capture a broader control snapshot than `form bubble`. WhisperBubble
enters an observe/plan/act loop, asks the configured computer-use provider for
one JSON turn at a time, then executes actions locally with AX
press/focus/value actions before falling back to screenshot coordinates,
center-clicks, pasteboard typing, key presses, drags, and scroll events.

Use logs to see whether planning or execution failed:

```bash
log stream --style compact --predicate 'subsystem == "com.mukul.WhisperBubble" && category == "Commands"'
log stream --style compact --predicate 'subsystem == "com.mukul.WhisperBubble" && category == "Accessibility"'
```

The Accessibility line `Computer-use observation ...` shows how many controls,
nodes, and labels were visible. The newest trace under this folder shows each
observation, provider decision, approval pause, and execution result:

```text
~/Library/Application Support/com.mukul.WhisperBubble/ComputerUseTraces
```

Dropdowns work best when the app exposes an `AXComboBox`, `AXPopUpButton`, web
select, or menu item labels after opening. If the target app hides those details,
try a more explicit command like `open country computer bubble`, then
`select India computer bubble`.

If a run says `Computer use timed out`, compare timestamps across the
ComputerUseTraces and LLMTraces folders. Long provider turns, repeated
wait/observe decisions, or observations that only show browser chrome usually
mean the model could not see a semantic target. Current providers receive
screenshots as native image parts when the image fits the inline budget, so the
next thing to inspect is whether the provider decision used coordinates or kept
waiting for AX controls that never appeared.

If the menu's computer-use provider health check fails, verify the separate
computer-use provider, model, and thinking settings. General rewrite LLM health
can pass while the computer-use provider is misconfigured.

High-risk turns such as submit, send, delete, purchase, pay, book, confirm,
approve, upload, share, login, password, credential, OTP, MFA, or 2FA should
pause in the approval bubble unless Computer Use Full Access is enabled. If a
workflow stalls at approval, inspect the `approval_required` trace entry and
then approve or cancel from the bubble.
