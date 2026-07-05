# Testing Matrix

Use this matrix before calling a v2 release candidate complete.

`./script/v2_acceptance_audit.sh` proves automated build/test/static invariants.
It does not replace the manual matrix below. Completion sign-off requires a
dated manual run with tester initials, target app/version where relevant, and
notes for any exception.

## Manual Run Record

```text
Date:
Tester:
macOS version:
WhisperBubble build/source revision:
Proxy config:
Audio device(s):
Clipboard manager used for pasteboard hygiene:
Displays/spaces tested:
Metrics snapshot before:
Metrics snapshot after:
Exceptions/product decisions:
```

After the run, inspect:

```bash
/usr/bin/python3 - <<'PY'
import json
from pathlib import Path

path = Path.home() / "Library/Application Support/com.mukul.WhisperBubble/Metrics/metrics.json"
snapshot = json.loads(path.read_text())
counters = snapshot.get("counters", {})
histograms = snapshot.get("histograms", {})
for key in [
    "insert.verify_pass",
    "insert.verify_fail",
    "insert.secure_input_hit",
    "realtime.connect_failure",
    "realtime.retry",
    "transcription.offline_fallback_use",
    "transcription.fallback_timer_fire",
]:
    print(f"{key}: {counters.get(key, 0)}")
print("ask.latency_ms samples:", len(histograms.get("ask.latency_ms", [])))
print("computer_use.turns samples:", len(histograms.get("computer_use.turns", [])))
print("computer_use.routine_turns samples:", len(histograms.get("computer_use.routine_turns", [])))
PY
```

## Automated Gates

Run from the repository root:

```bash
./script/v2_acceptance_audit.sh
```

Expected result: static PRD invariants pass, Swift and browser-extension tests
pass, the package builds, `git diff --check` is clean, and the staged
`dist/WhisperBubble.app` launches with a live process check.

Latest automated evidence: 2026-07-05 15:59 IST on macOS 26.5.1 passed with
242 Swift tests, 15 browser-extension tests, `swift build`, `git diff --check`,
launch verification, `insert.verify_fail = 0`, and 95 `ask.latency_ms` samples.
The manual matrix below was not run by this automated audit.

The audit includes these runnable evidence anchors:

| Area | Automated evidence | Manual evidence still required |
| --- | --- | --- |
| Realtime retry/fallback/prewarm | `RealtimeAudioBufferTests`, `RealtimeSessionCoordinatorTests`, `RealtimeWhisperClientSocketTests`, `TranscriptionCompletionFallbackTests`, `DictationCompletionCoordinatorTests` | proxy down/up restoration, 90s live dictation, no-mic, AirPods/device swap, mic permission revoke |
| Insertion reliability | `TextInsertionPlannerTests`, `InsertionServiceTests`, static secure-input/transient-pasteboard probes | app-specific insert targets, password fields, Terminal Secure Keyboard Entry, clipboard-manager history |
| Bubble/window/glass | `BubbleLayoutTests`, `BubbleSurfacePolicyTests`, `BubbleWindowInteractivityTests`, no `.glassEffect` static probe | macOS 26 visual pass, Reduce Transparency/Increase Contrast toggles, fullscreen/two-display positioning |
| Ask Mode | `AskCoordinatorTests`, `AskPromptBuilderTests`, `IntentRouterTests`, Azure/Gemini SSE static probes | live provider stream, dedicated shortcut, result-card interaction, `do it bubble` approval flow |
| Settings/history/personalization/routines | `DictationHistoryStoreTests`, `PersonalizationSettingsTests`, `ComputerUseRoutineStoreTests`, routine-prior loop test | Settings UI CRUD, history re-insert, routine save/run/rename/delete end to end |
| Computer-use/risk | `ComputerUseAgentLoopTests`, `ComputerUseBrowserSemanticsTests`, browser extension tests | live Chrome/Slack/Mail/VS Code focus behavior and approval UX |
| Metrics | `MetricsStoreTests`, audit metrics snapshot | after-matrix counter review, especially zero `insert.verify_fail` |

## Insert Targets

- TextEdit plain document.
- Notes note body.
- Mail compose body and subject.
- Chrome textarea.
- Chrome contenteditable field.
- Slack message composer.
- VS Code editor.
- Terminal with Secure Keyboard Entry disabled.
- Terminal with Secure Keyboard Entry enabled.
- Password field.

Pass criteria: text lands through AX or pasteboard as appropriate; Secure Event
Input copies instead of silently failing; failed inserts are recoverable from
History.

## Audio And Realtime

- Proxy up.
- Proxy down for the entire request.
- Proxy fails once, then returns.
- Realtime prewarm enabled, then first press after idle.
- Long dictation, 90 seconds or more.
- No-microphone machine or VM.
- AirPods or another input device connected mid-dictation.
- Microphone permission revoked mid-session.
- Hands-free mode for at least two minutes.
- Hands-free mode in normal room noise with default silence settings.

Pass criteria: no utterance is lost without an honest error or offline fallback;
long dictations do not visibly truncate without an update affordance; VAD does
not cut off mid-sentence at defaults.

## Environment

- Reduce Transparency toggled on and off while the app is running.
- Increase Contrast enabled.
- Two displays with different scale factors.
- Fullscreen Space.
- App idle for 10 minutes, then dictate.
- `~/.codex/config.toml` edited while the app is running.
- Shortcut conflict with another app.

Pass criteria: the bubble stays legible and positioned; config changes apply on
the next dictation; shortcut conflicts surface in health and setup UI.

## Flows

- Plain dictation.
- Release-with-review modifier.
- Escape cancel while listening.
- Sticky error click-dismiss.
- Copy-only command.
- Enter/Return-after-insert command.
- Tab/next-field command.
- Clear field command.
- Form fill.
- Last-insert revision.
- Live command feedback pill appears and disappears as suffixes are spoken.
- History copy, re-insert, and clear-all.
- Ask suffix.
- Dedicated Ask shortcut.
- Ask answer streams partial text before final enrichment.
- Ask stream interruption leaves partial text visible with a non-fatal status.
- Ask follow-up while the answer card is open.
- Suggested Ask action through `do it bubble`.
- Computer-use done.
- Computer-use ask-user.
- Computer-use failed.
- Computer-use approval.
- Computer-use host approval.
- Computer-use cancel/stop.
- Computer-use answer/artifact result card with copy/dismiss.
- Save a computer-use result as a routine.
- Run a saved routine with `run <name> bubble`.
- Rename and delete a routine from Settings > Computer Use.

## Computer-Use Agent-Level Scenarios

- In Chrome on a long public page, say `scroll down computer bubble`.
  Expected: the Chrome adapter badge appears, the page scrolls through the DOM
  adapter, and no AX fallback failure is shown.
- In Chrome on `https://example.com`, say
  `open the more information link computer bubble`.
  Expected: WhisperBubble observes the page, performs the link action only after
  any required host approval, observes the new page, and returns a done/result
  card rather than stopping after a single low-level action.
- In a safe text field or note app, say
  `write a short test message, then stop before sending computer bubble`.
  Expected: the agent types or prepares the message, avoids final send/submit
  without approval, and reports ask-user/approval if it reaches a risky action.

Pass criteria: each flow reaches the expected bubble state, leaves focus in the
right app, and records local metrics where applicable.

## Metrics Sign-Off

After the manual matrix, open Settings > Advanced and inspect the local metrics
summary. The release candidate should show:

- websocket connect attempts and retries for proxy-up/down cases;
- fallback timer and fallback transcription counts where exercised;
- insert strategies and verification outcomes;
- secure-input hits for protected fields;
- computer-use outcomes and turn counts;
- routine replay turn counts;
- Ask latency samples.

Completion sign-off requires zero insert-verify failures across the matrix run,
or a documented product decision for any target that cannot expose readable AX
state.
