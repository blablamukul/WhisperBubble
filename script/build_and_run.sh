#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="WhisperBubble"
BUNDLE_ID="com.mukul.WhisperBubble"
MIN_SYSTEM_VERSION="14.0"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
ASSETS_DIR="$ROOT_DIR/assets"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
INSTALLED_APP="/Applications/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"

stop_app() {
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true
}

ensure_artwork() {
  if [[ ! -f "$ASSETS_DIR/AppIcon.icns" || ! -f "$ASSETS_DIR/WhisperBubble-DMG.png" ]]; then
    "$ROOT_DIR/script/generate_artwork.swift"
  fi
}

build_app() {
  ensure_artwork
  swift build
  APP_BUILD_BINARY="$(swift build --show-bin-path)/$APP_NAME"

  rm -rf "$APP_BUNDLE"
  mkdir -p "$APP_MACOS" "$APP_RESOURCES"
  cp "$APP_BUILD_BINARY" "$APP_BINARY"
  cp "$ASSETS_DIR/AppIcon.icns" "$APP_RESOURCES/AppIcon.icns"
  chmod +x "$APP_BINARY"

  cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>WhisperBubble uses the microphone while you hold the push-to-talk shortcut.</string>
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>WhisperBubble uses on-device speech recognition only when the realtime transcription service is unavailable.</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>WhisperBubble inserts dictated text into the focused app.</string>
</dict>
</plist>
PLIST

  /usr/bin/codesign \
    --force \
    --deep \
    --sign - \
    --identifier "$BUNDLE_ID" \
    --requirements "=designated => identifier \"$BUNDLE_ID\"" \
    "$APP_BUNDLE" >/dev/null
}

open_app() {
  local target="${1:-$APP_BUNDLE}"
  /usr/bin/open -n "$target"
}

install_app() {
  build_app
  stop_app
  rm -rf "$INSTALLED_APP"
  /usr/bin/ditto "$APP_BUNDLE" "$INSTALLED_APP"
  /usr/bin/xattr -dr com.apple.quarantine "$INSTALLED_APP" >/dev/null 2>&1 || true
}

case "$MODE" in
  --build-only|build)
    build_app
    ;;
  run)
    stop_app
    build_app
    open_app "$APP_BUNDLE"
    ;;
  --install|install)
    install_app
    ;;
  --install-run|install-run)
    install_app
    open_app "$INSTALLED_APP"
    ;;
  --debug|debug)
    stop_app
    build_app
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    stop_app
    build_app
    open_app "$APP_BUNDLE"
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    stop_app
    build_app
    open_app "$APP_BUNDLE"
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    stop_app
    build_app
    open_app "$APP_BUNDLE"
    sleep 1
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|build|install|install-run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
