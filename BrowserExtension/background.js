const HOST_NAME = "com.mukul.whisperbubble.chrome_host";
const OWNED_GROUP_TITLE = "WhisperBubble";

let nativePort = null;
let reconnectTimer = null;
const ownedTabs = new Map();

connectNativeHost();

chrome.runtime.onInstalled.addListener(() => {
  connectNativeHost();
});

chrome.runtime.onStartup.addListener(() => {
  connectNativeHost();
});

chrome.tabs.onRemoved.addListener((tabId) => {
  ownedTabs.delete(tabId);
});

function connectNativeHost() {
  if (nativePort) {
    return;
  }

  try {
    nativePort = chrome.runtime.connectNative(HOST_NAME);
    nativePort.onMessage.addListener(handleNativeMessage);
    nativePort.onDisconnect.addListener(() => {
      nativePort = null;
      scheduleNativeReconnect();
    });
    clearNativeReconnect();
    postToNative({ type: "hello", extension_version: chrome.runtime.getManifest().version });
  } catch (error) {
    nativePort = null;
    scheduleNativeReconnect();
    console.warn("WhisperBubble native host unavailable", error);
  }
}

function scheduleNativeReconnect() {
  if (reconnectTimer) {
    return;
  }
  reconnectTimer = setTimeout(() => {
    reconnectTimer = null;
    connectNativeHost();
  }, 2000);
}

function clearNativeReconnect() {
  if (!reconnectTimer) {
    return;
  }
  clearTimeout(reconnectTimer);
  reconnectTimer = null;
}

async function handleNativeMessage(message) {
  try {
    switch (message.type) {
      case "list_tabs":
        return postToNative({
          id: message.id,
          type: "tabs",
          tabs: await listTabs()
        });
      case "active_tab":
        return postToNative({
          id: message.id,
          type: "tabs",
          tabs: [describeTab(await activeOrRequestedTab(message.tab_id))]
        });
      case "create_tab":
        return postToNative({
          id: message.id,
          type: "tabs",
          tabs: [await createOwnedTab(message)]
        });
      case "claim_tab":
        return postToNative({
          id: message.id,
          type: "tabs",
          tabs: [await claimTab(message.tab_id)]
        });
      case "create_owned_group":
        return postToNative({
          id: message.id,
          type: "tabs",
          tabs: await createOwnedGroup(message.tab_ids || [])
        });
      case "observe_tab":
        return postToNative({
          id: message.id,
          type: "dom_snapshot",
          snapshot: await observeTab(message.tab_id)
        });
      case "execute_actions":
        return postToNative({
          id: message.id,
          type: "action_result",
          result: await executeActions(message.tab_id, message.actions || [])
        });
      default:
        return postToNative({
          id: message.id,
          type: "error",
          reason: `Unsupported message type: ${message.type || ""}`
        });
    }
  } catch (error) {
    postToNative({
      id: message.id,
      type: "error",
      reason: error && error.message ? error.message : String(error)
    });
  }
}

function postToNative(payload) {
  connectNativeHost();
  if (!nativePort) {
    return;
  }
  nativePort.postMessage(payload);
}

async function listTabs() {
  const tabs = await chrome.tabs.query({});
  return tabs.map(describeTab);
}

async function createOwnedTab(message) {
  const tab = await chrome.tabs.create({
    url: message.url || "about:blank",
    active: message.active !== false
  });
  ownedTabs.set(tab.id, ownershipTokenFor(tab));
  await ensureOwnedGroup([tab.id]);
  return describeTab(tab);
}

async function claimTab(tabId) {
  const tab = await chrome.tabs.get(tabId);
  ownedTabs.set(tab.id, ownershipTokenFor(tab));
  await ensureOwnedGroup([tab.id]);
  return describeTab(tab);
}

async function createOwnedGroup(tabIds) {
  const ids = tabIds.length > 0 ? tabIds : Array.from(ownedTabs.keys());
  await ensureOwnedGroup(ids);
  const tabs = await Promise.all(ids.map((tabId) => chrome.tabs.get(tabId)));
  return tabs.map(describeTab);
}

async function ensureOwnedGroup(tabIds) {
  const ids = tabIds.filter((tabId) => Number.isInteger(tabId));
  if (ids.length === 0 || !chrome.tabGroups) {
    return null;
  }

  const groupId = await chrome.tabs.group({ tabIds: ids });
  await chrome.tabGroups.update(groupId, {
    title: OWNED_GROUP_TITLE,
    color: "blue"
  });
  return groupId;
}

async function observeTab(tabId) {
  const tab = await activeOrRequestedTab(tabId);
  const frames = await framesForTab(tab.id);
  const snapshots = [];

  for (const frame of frames) {
    try {
      const snapshot = await sendTabMessage(tab.id, {
        type: "collect_dom_snapshot"
      }, frame.frameId);
      snapshots.push({
        frame,
        snapshot
      });
    } catch (_error) {
      // Cross-origin or not-yet-ready frames can fail independently. Keep the
      // top-level page useful rather than dropping the whole observation.
    }
  }

  const topSnapshot = snapshots.find((entry) => entry.frame.frameId === 0)?.snapshot
    || snapshots[0]?.snapshot
    || {};
  const nodes = snapshots.flatMap((entry) => {
    const frameURL = entry.frame.url || "";
    return (entry.snapshot.nodes || []).map((node) => ({
      ...node,
      frame_id: entry.frame.frameId,
      iframe_path: node.iframe_path || (entry.frame.frameId === 0 ? "" : frameURL)
    }));
  });
  const visibleText = [];
  for (const entry of snapshots) {
    for (const text of entry.snapshot.visible_text || []) {
      if (text && !visibleText.includes(text)) {
        visibleText.push(text);
      }
    }
  }

  return {
    tab: describeTab(tab),
    page: topSnapshot.page || pageFromTab(tab),
    nodes,
    visible_text: visibleText.slice(0, 100)
  };
}

async function executeActions(tabId, actions) {
  const tab = await activeOrRequestedTab(tabId);
  const frames = await framesForTab(tab.id);
  const results = [];

  for (const action of actions) {
    const result = await executeActionInFrames(tab.id, frames, action);
    results.push(result);
    if (!result.succeeded) {
      break;
    }
  }

  return {
    tab: describeTab(tab),
    results
  };
}

async function executeActionInFrames(tabId, frames, action) {
  const candidates = candidateFramesForAction(frames, action);
  let lastResult = null;

  for (const frame of candidates) {
    try {
      const response = await sendTabMessage(tabId, {
        type: "execute_dom_actions",
        actions: [action]
      }, frame.frameId);
      const result = (response.results || [])[0] || {
        action,
        succeeded: false,
        message: "No DOM action result"
      };
      lastResult = result;
      if (result.succeeded || !String(result.message || "").includes("DOM target not found")) {
        return result;
      }
    } catch (error) {
      lastResult = {
        action,
        succeeded: false,
        message: error && error.message ? error.message : String(error)
      };
    }
  }

  return lastResult || {
    action,
    succeeded: false,
    message: "DOM target not found"
  };
}

async function sendTabMessage(tabId, message, frameId = 0) {
  try {
    return await chrome.tabs.sendMessage(tabId, message, { frameId });
  } catch (error) {
    await chrome.scripting.executeScript({
      target: { tabId, frameIds: [frameId] },
      files: ["contentScript.js"]
    });
    return chrome.tabs.sendMessage(tabId, message, { frameId });
  }
}

async function activeOrRequestedTab(tabId) {
  if (Number.isInteger(tabId)) {
    return chrome.tabs.get(tabId);
  }

  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  if (!tab) {
    throw new Error("No active Chrome tab is available.");
  }
  return tab;
}

async function framesForTab(tabId) {
  try {
    const frames = await chrome.webNavigation.getAllFrames({ tabId });
    return (frames || [])
      .map((frame) => ({
        frameId: frame.frameId,
        parentFrameId: frame.parentFrameId,
        url: frame.url || ""
      }))
      .sort((lhs, rhs) => lhs.frameId - rhs.frameId);
  } catch (_error) {
    return [{ frameId: 0, parentFrameId: -1, url: "" }];
  }
}

function candidateFramesForAction(frames, action) {
  const frameID = Number.isInteger(action.frame_id) ? action.frame_id : null;
  if (frameID !== null) {
    const frame = frames.find((candidate) => candidate.frameId === frameID);
    if (frame) return [frame];
  }

  const iframePath = String(action.iframe_path || "");
  if (iframePath) {
    const matches = frames.filter((frame) => frame.url === iframePath);
    if (matches.length > 0) return matches;
  }

  const topFrame = frames.find((frame) => frame.frameId === 0);
  const remaining = frames.filter((frame) => frame.frameId !== 0);
  return topFrame ? [topFrame, ...remaining] : frames;
}

function describeTab(tab) {
  return {
    tab_id: tab.id,
    window_id: tab.windowId,
    group_id: tab.groupId,
    url: tab.url || "",
    title: tab.title || "",
    is_active: Boolean(tab.active),
    is_owned: ownedTabs.has(tab.id),
    ownership_token: ownedTabs.get(tab.id) || ""
  };
}

function pageFromTab(tab) {
  return {
    url: tab.url || "",
    title: tab.title || "",
    is_loading: tab.status === "loading",
    viewport: {
      width: 0,
      height: 0,
      scroll_x: 0,
      scroll_y: 0,
      device_scale_factor: 1
    }
  };
}

function ownershipTokenFor(tab) {
  return `whisperbubble:${tab.windowId}:${tab.id}`;
}
