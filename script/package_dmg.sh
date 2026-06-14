#!/usr/bin/env bash
set -euo pipefail

APP_NAME="WhisperBubble"
VOL_NAME="WhisperBubble"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
ASSETS_DIR="$ROOT_DIR/assets"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_ROOT="$DIST_DIR/dmg-root"
RW_DMG="$DIST_DIR/$APP_NAME-rw.dmg"
FINAL_DMG="$DIST_DIR/$APP_NAME-Installer.dmg"
BACKGROUND_NAME="WhisperBubble-DMG.png"
VOLUME_PATH="/Volumes/$VOL_NAME"
WINDOW_LEFT=180
WINDOW_TOP=130
WINDOW_WIDTH=768
WINDOW_HEIGHT=512
WINDOW_RIGHT=$((WINDOW_LEFT + WINDOW_WIDTH))
WINDOW_BOTTOM=$((WINDOW_TOP + WINDOW_HEIGHT))
APP_ICON_X=161
APP_ICON_Y=250
APPLICATIONS_ICON_X=601
APPLICATIONS_ICON_Y=250

cd "$ROOT_DIR"

"$ROOT_DIR/script/build_and_run.sh" --build-only
"$ROOT_DIR/script/generate_artwork.swift" >/dev/null

rm -rf "$DMG_ROOT" "$RW_DMG" "$FINAL_DMG"
mkdir -p "$DMG_ROOT/.background"
/usr/bin/ditto "$APP_BUNDLE" "$DMG_ROOT/$APP_NAME.app"
cp "$ASSETS_DIR/$BACKGROUND_NAME" "$DMG_ROOT/.background/$BACKGROUND_NAME"
ln -s /Applications "$DMG_ROOT/Applications"

if [[ -d "$VOLUME_PATH" ]]; then
  hdiutil detach "$VOLUME_PATH" >/dev/null 2>&1 || true
fi

hdiutil create \
  -volname "$VOL_NAME" \
  -srcfolder "$DMG_ROOT" \
  -fs HFS+ \
  -format UDRW \
  -ov \
  "$RW_DMG" >/dev/null

ATTACH_OUTPUT="$(hdiutil attach "$RW_DMG" -readwrite -noverify -noautoopen)"
DEVICE="$(printf '%s\n' "$ATTACH_OUTPUT" | awk '/Apple_HFS/ {print $1; exit}')"

cleanup() {
  if [[ -n "${DEVICE:-}" ]]; then
    hdiutil detach "$DEVICE" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

osascript <<OSA >/dev/null 2>&1 || true
tell application "Finder"
  tell disk "$VOL_NAME"
    open
    delay 0.7
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {$WINDOW_LEFT, $WINDOW_TOP, $WINDOW_RIGHT, $WINDOW_BOTTOM}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 96
    set background picture of viewOptions to file ".background:$BACKGROUND_NAME"
    set position of item "$APP_NAME.app" of container window to {$APP_ICON_X, $APP_ICON_Y}
    set position of item "Applications" of container window to {$APPLICATIONS_ICON_X, $APPLICATIONS_ICON_Y}
    update without registering applications
    delay 0.6
    close
  end tell
end tell
OSA

sync
hdiutil detach "$DEVICE" >/dev/null
DEVICE=""
trap - EXIT

hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$FINAL_DMG" >/dev/null
hdiutil verify "$FINAL_DMG" >/dev/null
rm -rf "$RW_DMG" "$DMG_ROOT"

echo "$FINAL_DMG"
