#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH="${TMPDIR:-/tmp}/whisperbubble-chrome-adapter-test"

cd "$ROOT_DIR"

node --check BrowserExtension/background.js
node --check BrowserExtension/contentScript.js
node --test BrowserExtension/test/*.test.mjs
python3 -m py_compile script/probe_chrome_adapter_live.py

swift test \
  --scratch-path "$SCRATCH/swiftpm" \
  --filter ComputerUseBrowserSemanticsTests

swift build \
  --scratch-path "$SCRATCH/chrome-host" \
  --product WhisperBubbleChromeHost

bash -n script/install_chrome_adapter_dev.sh
