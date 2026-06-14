# Development

WhisperBubble lives at:

```text
/Users/mukul/PythonProjects/WhisperBubble
```

It is a SwiftPM macOS app that is staged as a real `.app` bundle before launch.
Do not run the raw SwiftPM executable for UI testing, because permissions,
bundle identity, and menu bar behavior are tied to the app bundle.

## Commands

Build and run the project-local bundle:

```bash
./script/build_and_run.sh
```

Build and verify the process launches:

```bash
./script/build_and_run.sh --verify
```

Install into `/Applications` and launch the installed copy:

```bash
./script/build_and_run.sh install-run
```

Build the drag-to-Applications installer DMG:

```bash
./script/package_dmg.sh
```

## Development Flow

1. Edit source in `Sources/WhisperBubble`.
2. Run `./script/build_and_run.sh --verify`.
3. When the change is ready to dogfood, run `./script/build_and_run.sh install-run`.
4. When the app feels shippable, run `./script/package_dmg.sh`.

The source stays in `~/PythonProjects/WhisperBubble`; `/Applications` receives
only the built app bundle.

## Permissions During Iteration

The app uses the stable bundle identifier:

```text
com.mukul.WhisperBubble
```

The build script signs the app with an ad-hoc signature and stable designated
requirement so macOS permissions are less likely to drift between rebuilds. If
macOS still shows stale Accessibility or Microphone behavior, remove
WhisperBubble from the relevant privacy list and add the currently launched app
again.
