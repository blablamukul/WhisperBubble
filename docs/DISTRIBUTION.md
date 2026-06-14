# Distribution

WhisperBubble ships locally as a drag-to-Applications DMG.

## Build The Installer

```bash
./script/package_dmg.sh
```

The output is:

```text
dist/WhisperBubble-Installer.dmg
```

The DMG contains:

- `WhisperBubble.app`
- `Applications` symlink
- Custom Finder background artwork
- App icon generated from `script/generate_artwork.swift`

## Install

Open the DMG and drag `WhisperBubble.app` to `Applications`.

The development shortcut is:

```bash
./script/build_and_run.sh install-run
```

That builds the app, copies it to `/Applications/WhisperBubble.app`, and launches
the installed copy.

## Signing

The app is currently signed ad-hoc with a stable bundle identifier:

```text
com.mukul.WhisperBubble
```

That is enough for local development and private use on this Mac. Public
distribution would require a Developer ID certificate, hardened runtime, and
notarization.

## Notarization Readiness

This project is not notarized yet. Before sharing outside this Mac, add:

- Developer ID Application signing identity.
- Hardened runtime configuration.
- Notarization upload and staple step.
- A final `spctl` assessment on the installed app.
