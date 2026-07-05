import assert from "node:assert/strict";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

const backgroundURL = pathToFileURL(new URL("../background.js", import.meta.url).pathname).href;

function eventSink() {
  return {
    listeners: [],
    addListener(listener) {
      this.listeners.push(listener);
    }
  };
}

async function loadBackground() {
  const postedMessages = [];
  globalThis.__WHISPERBUBBLE_BACKGROUND_TEST__ = true;
  globalThis.chrome = {
    runtime: {
      getManifest() {
        return { version: "test" };
      },
      connectNative() {
        return {
          onMessage: eventSink(),
          onDisconnect: eventSink(),
          postMessage(message) {
            postedMessages.push(message);
          }
        };
      },
      onInstalled: eventSink(),
      onStartup: eventSink()
    },
    tabs: {
      onRemoved: eventSink()
    },
    tabGroups: {},
    scripting: {},
    webNavigation: {}
  };

  await import(`${backgroundURL}?cacheBust=${Date.now()}-${Math.random()}`);
  return {
    api: globalThis.__whisperBubbleBackgroundTestAPI,
    postedMessages
  };
}

test("mergedDOMSnapshotForTab preserves readable page content from content scripts", async () => {
  const { api } = await loadBackground();
  const tab = {
    id: 12,
    windowId: 4,
    groupId: -1,
    url: "https://example.test/article",
    title: "Article",
    active: true,
    status: "complete"
  };

  const merged = api.mergedDOMSnapshotForTab(tab, [{
    frame: { frameId: 0, url: "https://example.test/article" },
    snapshot: {
      page: {
        url: "https://example.test/article",
        title: "Article",
        is_loading: false,
        viewport: { width: 1200, height: 700, scroll_x: 0, scroll_y: 0, device_scale_factor: 2 }
      },
      nodes: [{ stable_key: "a:home", text: "Home" }],
      visible_text: ["Home"],
      page_content: {
        title: "A Useful Article",
        text: "This is the readable article body that should reach the native app.",
        block_count: 2,
        char_count: 66,
        truncated: false,
        source: "article"
      }
    }
  }]);

  assert.equal(merged.page_content.title, "A Useful Article");
  assert.match(merged.page_content.text, /readable article body/);
  assert.equal(merged.nodes[0].frame_id, 0);
});

test("mergedDOMSnapshotForTab chooses richer frame page content when top frame is sparse", async () => {
  const { api } = await loadBackground();
  const tab = {
    id: 13,
    windowId: 4,
    groupId: -1,
    url: "https://example.test/shell",
    title: "Shell",
    active: true,
    status: "complete"
  };

  const merged = api.mergedDOMSnapshotForTab(tab, [
    {
      frame: { frameId: 0, url: "https://example.test/shell" },
      snapshot: {
        page: { url: "https://example.test/shell", title: "Shell", is_loading: false },
        nodes: [],
        visible_text: ["Shell"],
        page_content: { title: "Shell", text: "", block_count: 0, char_count: 0, truncated: false, source: "body" }
      }
    },
    {
      frame: { frameId: 2, url: "https://reader.example.test/article" },
      snapshot: {
        nodes: [{ stable_key: "button:share", text: "Share" }],
        visible_text: ["Share"],
        page_content: {
          title: "Embedded Report",
          text: "The embedded report contains the real prose and should win over a sparse shell.",
          block_count: 3,
          char_count: 78,
          truncated: false,
          source: "main role=main"
        }
      }
    }
  ]);

  assert.equal(merged.page_content.title, "Embedded Report");
  assert.equal(merged.nodes[0].iframe_path, "https://reader.example.test/article");
  assert.deepEqual(merged.visible_text, ["Shell", "Share"]);
});

test("navigationURLForAction accepts URL-like targets and rejects instruction sentences", async () => {
  const { api } = await loadBackground();

  assert.equal(
    api.navigationURLForAction({ text: "docs.google.com/document/u/0/create" }),
    "https://docs.google.com/document/u/0/create"
  );
  assert.equal(
    api.navigationURLForAction({
      text: "google docs and write an essay on ChatGPT versus Claude. Use bold text and use tables if possible"
    }),
    null
  );
});
