#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

section() {
  printf '\n== %s ==\n' "$1"
}

require_pattern() {
  local label="$1"
  local pattern="$2"
  shift 2

  if rg -n "$pattern" "$@" >/dev/null; then
    echo "OK: ${label}"
  else
    echo "Missing required PRD invariant: ${label}" >&2
    echo "Pattern: ${pattern}" >&2
    exit 1
  fi
}

forbid_pattern() {
  local label="$1"
  local pattern="$2"
  shift 2

  if rg -n "$pattern" "$@"; then
    echo "Unexpected PRD invariant violation: ${label}" >&2
    echo "Pattern: ${pattern}" >&2
    exit 1
  fi
  echo "OK: ${label}"
}

section "System"
sw_vers

section "Static PRD Invariants"
if rg -n '\.glassEffect|glassEffect\(' Sources/WhisperBubble; then
  echo "Unexpected SwiftUI glassEffect usage in WhisperBubble sources." >&2
  exit 1
fi
echo "No SwiftUI .glassEffect usage found in Sources/WhisperBubble."

MODEL_LINES="$(wc -l < Sources/WhisperBubble/Models/WhisperBubbleModel.swift | tr -d ' ')"
echo "WhisperBubbleModel.swift lines: ${MODEL_LINES}"
if [[ "$MODEL_LINES" -gt 600 ]]; then
  echo "WhisperBubbleModel.swift exceeds PRD facade target." >&2
  exit 1
fi

LLM_FACADE_LINES="$(wc -l < Sources/WhisperBubble/Services/LLMService.swift | tr -d ' ')"
echo "LLMService.swift lines: ${LLM_FACADE_LINES}"
if [[ "$LLM_FACADE_LINES" -gt 600 ]]; then
  echo "LLMService.swift exceeds PRD facade target." >&2
  exit 1
fi

if ! rg -n 'typealias DictationSession|currentSession = DictationSession' \
  Sources/WhisperBubble/Services/RealtimeSessionCoordinator.swift \
  Sources/WhisperBubble/Models/WhisperBubbleModel.swift >/dev/null; then
  echo "DictationSession/currentSession invariant not found." >&2
  exit 1
fi
echo "DictationSession/currentSession invariant found."

section "Static PRD Feature Probes"
require_pattern "window-level macOS glass host" "NSGlassEffectView" Sources/WhisperBubble/Services/BubbleWindowController.swift
require_pattern "reduce-transparency surface policy" "accessibilityDisplayShouldReduceTransparency" Sources/WhisperBubble/Services/BubbleWindowController.swift
require_pattern "secure event input detection" "IsSecureEventInputEnabled" Sources/WhisperBubble/Services/AccessibilityBridge.swift
require_pattern "transient pasteboard marker" "org\\.nspasteboard\\.TransientType" Sources/WhisperBubble/Services/AccessibilityBridge.swift
require_pattern "pasteboard access behavior guard" "accessBehavior" Sources/WhisperBubble/Services/AccessibilityBridge.swift
require_pattern "pasteboard no-capture restore clears temporary contents" "testRestoreWithoutCapturedItemsClearsTemporaryContents" Tests/WhisperBubbleTests/PasteboardSnapshotTests.swift
forbid_pattern "plain AccessibilityBridge pasteboard string writes" "pasteboard\\.setString" Sources/WhisperBubble/Services/AccessibilityBridge.swift
require_pattern "App Nap user-initiated activity assertion" "beginActivity" Sources/WhisperBubble/Models/WhisperBubbleModel.swift
require_pattern "on-device fallback transcription service" "FallbackTranscriptionService" Sources/WhisperBubble/Services/FallbackTranscriptionService.swift
require_pattern "long fallback audio retention test" "testRetainedFallbackAudioIsNotTrimmedByReplayLimit" Tests/WhisperBubbleTests/RealtimeAudioBufferTests.swift
require_pattern "ready websocket close stream-error test" "testCloseAfterReadyReportsStreamError" Tests/WhisperBubbleTests/RealtimeWhisperClientSocketTests.swift
require_pattern "empty preview fallback preserves late final test" "testEmptyPreviewFallbackDoesNotBlockLateRealtimeFinal" Tests/WhisperBubbleTests/RealtimeSessionCoordinatorTests.swift
require_pattern "prewarm reuse test" "testPrewarmedMatchingClientIsConsumedWithoutColdConnect" Tests/WhisperBubbleTests/RealtimeSessionCoordinatorTests.swift
require_pattern "prewarm identity mismatch test" "testPrewarmIdentityMismatchDisconnectsWarmClientAndUsesColdConnect" Tests/WhisperBubbleTests/RealtimeSessionCoordinatorTests.swift
require_pattern "config refresh test" "testProviderRefreshesWhenConfigModificationDateChanges" Tests/WhisperBubbleTests/CodexProxyConfigTests.swift
require_pattern "config cache mtime test" "testProviderKeepsCachedConfigWhenModificationDateIsUnchanged" Tests/WhisperBubbleTests/CodexProxyConfigTests.swift
require_pattern "late full-transcript update affordance test" "testLateRealtimeFinalAfterPreviewFallbackOffersFullTranscriptUpdate" Tests/WhisperBubbleTests/DictationCompletionCoordinatorTests.swift
require_pattern "implicit Ask with visible fields regression" "testPlainInterrogativeOutsideTextFieldRoutesToQuestionEvenWithVisibleFields" Tests/WhisperBubbleTests/IntentRouterTests.swift
require_pattern "dedicated Ask personalization test" "testDedicatedAskUsesPersonalizedTranscript" Tests/WhisperBubbleTests/DictationCompletionCoordinatorTests.swift
require_pattern "phonetic Ask command regression" "testAskCommandRoutesThroughPhoneticBubbleTranscript" Tests/WhisperBubbleTests/DictationCommandParserTests.swift
require_pattern "Devanagari computer command regression" "testDevanagariComputerCommandRoutesToAppControlPlanner" Tests/WhisperBubbleTests/DictationCommandParserTests.swift
require_pattern "English Devanagari transcript repair regression" "testEnglishDevanagariTranscriptRepairsBeforeInsert" Tests/WhisperBubbleTests/DictationCompletionCoordinatorTests.swift
require_pattern "English realtime omits unsupported prompt parameter" "testSessionUpdateOmitsUnsupportedPromptForEnglish" Tests/WhisperBubbleTests/RealtimeWhisperClientPayloadTests.swift
require_pattern "Settings retained AppKit window controller" "SettingsWindowController" Sources/WhisperBubble/Services/SettingsWindowController.swift
require_pattern "Ask Azure SSE streaming" "streamingPayload\\[\"stream\"\\] = true" Sources/WhisperBubble/Services/LLMProviderClients.swift
require_pattern "Ask Gemini SSE streaming" "streamGenerateContent\\?alt=sse" Sources/WhisperBubble/Services/LLMProviderClients.swift
require_pattern "Ask partial-stream error test" "Partial answer" Tests/WhisperBubbleTests/AskCoordinatorTests.swift
require_pattern "Ask sparse enrichment guard test" "testLongAnswerIgnoresSparseEnrichmentDisplaySpec" Tests/WhisperBubbleTests/AskCoordinatorTests.swift
require_pattern "Ask failure metric" "ask\\.failure" Sources/WhisperBubble/Services/MetricsStore.swift
require_pattern "Ask partial drop metric" "ask\\.partial_stream_drop" Sources/WhisperBubble/Services/MetricsStore.swift
require_pattern "history store" "DictationHistoryStore" Sources/WhisperBubble/Services/DictationHistoryStore.swift Tests/WhisperBubbleTests/DictationHistoryStoreTests.swift
require_pattern "history reinsert sticky failure test" "testFailedHistoryReinsertShowsStickyFailureState" Tests/WhisperBubbleTests/HistoryReinsertTests.swift
require_pattern "computer-use routine store" "ComputerUseRoutineStore" Sources/WhisperBubble/Services/ComputerUseRoutineStore.swift Tests/WhisperBubbleTests/ComputerUseRoutineStoreTests.swift
require_pattern "routine prior replay test" "testRoutinePriorIsPassedToProviderWhileLoopStillObserves" Tests/WhisperBubbleTests/ComputerUseAgentLoopTests.swift
require_pattern "app profile override test" "testAppProfileOverrideSuppliesRewriteStyleHint" Tests/WhisperBubbleTests/PersonalizationSettingsTests.swift
require_pattern "personalization row update test" "testUpdatesExistingPersonalizationRowsByIdentity" Tests/WhisperBubbleTests/PersonalizationSettingsTests.swift
require_pattern "app profile duplicate update test" "testUpdatingAppProfileBundleRemovesDuplicateBundleOverride" Tests/WhisperBubbleTests/PersonalizationSettingsTests.swift
require_pattern "metrics store" "MetricsStore" Sources/WhisperBubble/Services/MetricsStore.swift Tests/WhisperBubbleTests/MetricsStoreTests.swift
require_pattern "metrics opt-out test" "testMetricsOptOutSuppressesNewSamples" Tests/WhisperBubbleTests/MetricsStoreTests.swift
require_pattern "blocked computer-use outcome in settings metrics" "CU Blocked" Sources/WhisperBubble/Views/SettingsView.swift
require_pattern "friendly failure message test" "testURLErrorDomainDoesNotLeakToFailureBubble" Tests/WhisperBubbleTests/FailureMessageTests.swift
require_pattern "element-level submit risk test" "testResolvedSubmitButtonIsHighRisk" Tests/WhisperBubbleTests/ComputerUseAgentLoopTests.swift
require_pattern "element-level cancel-chip risk test" "testResolvedFilterCancelChipIsNotHighRisk" Tests/WhisperBubbleTests/ComputerUseAgentLoopTests.swift
require_pattern "Chrome DOM global scroll regression" "testBrowserAwareBackendRoutesGlobalScrollThroughChromeDOM" Tests/WhisperBubbleTests/ComputerUseBrowserSemanticsTests.swift
require_pattern "manual computer-use agent scenarios" "^## Computer-Use Agent-Level Scenarios" docs/TESTING.md
require_pattern "documented manual matrix" "^# Testing Matrix" docs/TESTING.md

section "Swift Tests"
swift test

section "Swift Build"
swift build

section "Browser Extension"
npm --prefix BrowserExtension run check
npm --prefix BrowserExtension test

section "Diff Hygiene"
git diff --check

section "Launch Verification"
./script/build_and_run.sh --verify
if pgrep -x WhisperBubble >/dev/null; then
  echo "WhisperBubble process is running."
else
  echo "WhisperBubble process was not found after verification." >&2
  exit 1
fi

section "Metrics Snapshot"
METRICS_PATH="$HOME/Library/Application Support/com.mukul.WhisperBubble/Metrics/metrics.json"
if [[ -f "$METRICS_PATH" ]]; then
  echo "$METRICS_PATH"
  /usr/bin/python3 - "$METRICS_PATH" <<'PY'
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
snapshot = json.loads(path.read_text())
counters = snapshot.get("counters", {})
histograms = snapshot.get("histograms", {})
print("updatedAt:", snapshot.get("updatedAt"))
print("insert.verify_fail:", counters.get("insert.verify_fail", 0))
print("insert.verify_pass:", counters.get("insert.verify_pass", 0))
print("ask.latency_ms samples:", len(histograms.get("ask.latency_ms", [])))
PY
else
  echo "No metrics snapshot found at $METRICS_PATH"
fi

section "Audit Result"
echo "Automated v2 acceptance audit completed."
echo "Manual docs/TESTING.md matrix is still required before PRD completion sign-off."
