#!/usr/bin/env bash
set -euo pipefail

if [[ $# -gt 1 ]]; then
  cat >&2 <<'USAGE'
Usage:
  script/install_chrome_adapter_dev.sh [chrome-extension-id]

Load BrowserExtension as an unpacked Chrome extension first. The development
manifest has a fixed key, so the extension id can usually be derived
automatically. Pass an explicit id only if Chrome shows a different one.
USAGE
  exit 2
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
extension_id="${1:-}"
scratch="${TMPDIR:-/tmp}/whisperbubble-chrome-host-build"
host_install_dir="${HOME}/Library/Application Support/WhisperBubble/ChromeHost"
host_install_path="${host_install_dir}/WhisperBubbleChromeHost"
manifest_dir="${HOME}/Library/Application Support/Google/Chrome/NativeMessagingHosts"
manifest_path="${manifest_dir}/com.mukul.whisperbubble.chrome_host.json"

if [[ -z "$extension_id" ]]; then
  extension_id="$(
    MANIFEST_PATH="$repo_root/BrowserExtension/manifest.json" python3 - <<'PY'
import base64
import hashlib
import json
import os
import sys

with open(os.environ["MANIFEST_PATH"], "r", encoding="utf-8") as manifest_file:
    key = json.load(manifest_file).get("key", "")

if not key:
    sys.exit(1)

digest = hashlib.sha256(base64.b64decode(key)).digest()[:16]
print("".join(chr(ord("a") + (byte >> 4)) + chr(ord("a") + (byte & 15)) for byte in digest))
PY
  )" || {
    echo "Could not derive extension id from BrowserExtension/manifest.json; pass it explicitly." >&2
    exit 2
  }
fi

if [[ ! "$extension_id" =~ ^[a-p]{32}$ ]]; then
  echo "Invalid Chrome extension id: $extension_id" >&2
  exit 2
fi

swift build \
  --package-path "$repo_root" \
  --scratch-path "$scratch" \
  --product WhisperBubbleChromeHost

host_path="${scratch}/arm64-apple-macosx/debug/WhisperBubbleChromeHost"
if [[ ! -x "$host_path" ]]; then
  host_path="${scratch}/debug/WhisperBubbleChromeHost"
fi

mkdir -p "$host_install_dir"
/usr/bin/ditto "$host_path" "$host_install_path"
chmod +x "$host_install_path"

mkdir -p "$manifest_dir"
cat > "$manifest_path" <<JSON
{
  "name": "com.mukul.whisperbubble.chrome_host",
  "description": "WhisperBubble Chrome DOM adapter native messaging host",
  "path": "$host_install_path",
  "type": "stdio",
  "allowed_origins": [
    "chrome-extension://${extension_id}/"
  ]
}
JSON

echo "Installed native host manifest:"
echo "$manifest_path"
echo "Installed native host executable:"
echo "$host_install_path"
echo "Allowed Chrome extension id:"
echo "$extension_id"
echo
echo "Restart or reload the WhisperBubble Browser Adapter extension in Chrome."
