# WhisperBubble Browser Adapter

This is the Chrome MV3 extension scaffold for WhisperBubble's DOM adapter.

Current status:

- `background.js` connects to the native host
  `com.mukul.whisperbubble.chrome_host`.
- It can list tabs, create a tab, claim an existing tab, create the
  WhisperBubble tab group, request DOM snapshots across available frames, and
  forward DOM actions to the matching frame when frame context is known.
- `contentScript.js` collects generic DOM node semantics and executes generic
  DOM actions by stable key.
- The SwiftPM package builds `WhisperBubbleChromeHost`, which currently
  completes the native messaging handshake and relays messages to the running
  WhisperBubble app bridge. The native host keeps retrying the app bridge so
  Chrome can be opened before WhisperBubble.

Development install:

1. Open `chrome://extensions`.
2. Turn on Developer mode.
3. Load `BrowserExtension/` as an unpacked extension.
4. Run:

```bash
script/install_chrome_adapter_dev.sh
```

5. Reload the unpacked extension.

The installer copies the native host executable into
`~/Library/Application Support/WhisperBubble/ChromeHost/` and writes Chrome's
native host manifest to
`~/Library/Application Support/Google/Chrome/NativeMessagingHosts/`.
The unpacked development extension uses a fixed manifest key, so its Chrome id
should be `eggfogalhjcdmdflkfhpdjflbmmohnck`. If Chrome shows a different id,
rerun `script/install_chrome_adapter_dev.sh <chrome-extension-id>`.
Production packaging still needs to replace this development install with an
app-bundled or first-run installed host.

Local checks:

```bash
npm --prefix BrowserExtension test
script/test_chrome_adapter.sh
```

Live smoke for an installed unpacked extension:

```bash
script/probe_chrome_adapter_live.py --take-over-port
```

Use `--set-value Label=Value` to verify DOM-native form filling on the active
Chrome tab. The probe temporarily owns the app bridge port, then reopens
WhisperBubble.
