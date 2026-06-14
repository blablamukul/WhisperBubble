#!/usr/bin/env node

const url = "ws://127.0.0.1:37373/openai/v1/realtime?api-version=2025-04-01-preview&intent=transcription";

const ws = new WebSocket(url);
const timer = setTimeout(() => {
  console.error("Timed out waiting for session.updated");
  process.exit(1);
}, 8000);

ws.addEventListener("open", () => {
  ws.send(
    JSON.stringify({
      type: "session.update",
      session: {
        type: "transcription",
        audio: {
          input: {
            format: {
              type: "audio/pcm",
              rate: 24000,
            },
            transcription: {
              model: "gpt-realtime-whisper",
              language: "en",
              delay: "low",
            },
            turn_detection: null,
          },
        },
      },
    }),
  );
});

ws.addEventListener("message", (event) => {
  const payload = JSON.parse(String(event.data));
  if (payload.type === "session.updated") {
    clearTimeout(timer);
    console.log("Realtime transcription probe OK");
    ws.close();
    process.exit(0);
  }
  if (payload.type === "error") {
    clearTimeout(timer);
    console.error(payload.error?.message || JSON.stringify(payload));
    process.exit(1);
  }
});

ws.addEventListener("error", () => {
  clearTimeout(timer);
  console.error("WebSocket probe failed");
  process.exit(1);
});
