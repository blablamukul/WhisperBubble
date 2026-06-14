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

For Gemini, launch the app with one of these environment variables available:

```text
GEMINI_API_KEY
GOOGLE_API_KEY
GOOGLE_GENERATIVE_AI_API_KEY
```
