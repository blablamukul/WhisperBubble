(() => {
if (globalThis.__whisperBubbleBrowserAdapterLoaded) {
  return;
}
globalThis.__whisperBubbleBrowserAdapterLoaded = true;

const INTERACTIVE_SELECTOR = [
  "a[href]",
  "button",
  "input",
  "textarea",
  "select",
  "[role]",
  "[contenteditable='true']",
  "[tabindex]:not([tabindex='-1'])"
].join(",");

const MAX_SNAPSHOT_NODES = 240;

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (message.type === "collect_dom_snapshot") {
    sendResponse(collectDOMSnapshot());
    return true;
  }

  if (message.type === "execute_dom_actions") {
    executeDOMActions(message.actions || [])
      .then((results) => sendResponse({ results }))
      .catch((error) => sendResponse({
        results: [{
          succeeded: false,
          message: error && error.message ? error.message : String(error)
        }]
      }));
    return true;
  }

  return false;
});

function collectDOMSnapshot() {
  const nodes = prioritizedSnapshotElements(
    Array.from(document.querySelectorAll(INTERACTIVE_SELECTOR)).filter(isVisible)
  )
    .slice(0, MAX_SNAPSHOT_NODES)
    .map(snapshotNode);

  return {
    page: {
      url: location.href,
      title: document.title,
      is_loading: document.readyState !== "complete",
      viewport: {
        width: window.innerWidth,
        height: window.innerHeight,
        scroll_x: window.scrollX,
        scroll_y: window.scrollY,
        device_scale_factor: window.devicePixelRatio || 1
      }
    },
    nodes,
    visible_text: visibleTextSnippets(nodes)
  };
}

function prioritizedSnapshotElements(elements) {
  return elements
    .map((element, index) => ({
      element,
      index,
      priority: snapshotPriority(element)
    }))
    .sort((left, right) => {
      if (right.priority !== left.priority) {
        return right.priority - left.priority;
      }
      return left.index - right.index;
    })
    .map((entry) => entry.element);
}

function snapshotPriority(element) {
  const rect = element.getBoundingClientRect();
  let priority = 0;

  if (isInViewport(rect)) priority += 1000;
  if (document.activeElement === element) priority += 900;
  if (isEditableElement(element)) priority += 700;
  if (closestElement(element, isDialogElement)) priority += 600;
  if (hasUsefulName(element)) priority += 120;
  if (["button", "link"].includes(roleFor(element))) priority += 40;

  return priority;
}

function isInViewport(rect) {
  const left = rect.left ?? rect.x ?? 0;
  const top = rect.top ?? rect.y ?? 0;
  const right = rect.right ?? left + (rect.width || 0);
  const bottom = rect.bottom ?? top + (rect.height || 0);
  return bottom >= 0 &&
    right >= 0 &&
    top <= window.innerHeight &&
    left <= window.innerWidth;
}

async function executeDOMActions(actions) {
  const results = [];
  for (const action of actions) {
    const result = await executeDOMAction(action);
    results.push(result);
    if (!result.succeeded) {
      break;
    }
    await delay(80);
  }
  return results;
}

async function executeDOMAction(action) {
  const element = findTarget(action);
  const actionName = normalizedAction(action.action || action.type || "");

  if (!element && requiresTarget(actionName)) {
    return {
      action,
      succeeded: false,
      message: "DOM target not found"
    };
  }

  switch (actionName) {
    case "click":
      element.click();
      return verified(action, true, "OK");
    case "focus":
      element.focus();
      return verified(action, document.activeElement === element, "Focused");
    case "type":
      return setTextLikeValue(action, element, (action.text || action.value || ""), false);
    case "set_value":
      return setTextLikeValue(action, element, (action.text || action.value || ""), true);
    case "select":
      return selectValue(action, element, action.value || action.text || "");
    case "check":
      return setChecked(action, element, true);
    case "uncheck":
      return setChecked(action, element, false);
    case "toggle":
      element.click();
      return verified(action, true, "OK");
    case "press_key":
      return pressKey(action, element || document.activeElement, action.key || "");
    case "scroll":
      window.scrollBy(action.dx || 0, action.dy || scrollDelta(action.direction || ""));
      return verified(action, true, "OK");
    case "wait":
    case "observe":
    case "screenshot":
      await delay(Math.min(Math.max((action.seconds || 0.4) * 1000, 50), 10000));
      return verified(action, true, "OK");
    default:
      return verified(action, false, `Unsupported DOM action: ${actionName}`);
  }
}

function snapshotNode(element) {
  const rect = element.getBoundingClientRect();
  const style = getComputedStyle(element);
  const labelText = labelFor(element);
  const text = textPreview(element);
  const value = "value" in element ? String(element.value || "") : "";

  return {
    stable_key: stableKeyFor(element),
    role: element.getAttribute("role") || inferredRole(element),
    tag: element.tagName.toLowerCase(),
    type: element.getAttribute("type") || "",
    aria_label: element.getAttribute("aria-label") || "",
    label_text: labelText,
    placeholder: element.getAttribute("placeholder") || "",
    title: element.getAttribute("title") || "",
    alt: element.getAttribute("alt") || "",
    text,
    value,
    rect: {
      x: rect.x,
      y: rect.y,
      width: rect.width,
      height: rect.height
    },
    css_visibility: style.visibility,
    css_display: style.display,
    css_pointer_events: style.pointerEvents,
    is_focused: document.activeElement === element,
    is_checked: Boolean(element.checked),
    is_selected: Boolean(element.selected),
    is_disabled: Boolean(element.disabled || element.getAttribute("aria-disabled") === "true"),
    is_readonly: Boolean(element.readOnly || element.getAttribute("aria-readonly") === "true"),
    is_required: Boolean(element.required || element.getAttribute("aria-required") === "true"),
    dom_path: domPathFor(element),
    iframe_path: iframePath(),
    shadow_path: "",
    nearby_text: nearbyText(element),
    form_context: formContext(element)
  };
}

function findTarget(action) {
  const stableKey = action.stable_key || action.node_key || action.dom_path || "";
  if (!stableKey) {
    return null;
  }

  return Array.from(document.querySelectorAll(INTERACTIVE_SELECTOR))
    .find((element) => stableKeyFor(element) === stableKey || domPathFor(element) === stableKey) || null;
}

function setTextLikeValue(action, element, text, replace) {
  element.focus();
  if (replace && "value" in element) {
    element.value = "";
  }

  if ("value" in element) {
    element.value = replace ? text : `${element.value || ""}${text}`;
    element.dispatchEvent(new InputEvent("input", { bubbles: true, inputType: "insertText", data: text }));
    element.dispatchEvent(new Event("change", { bubbles: true }));
    return verified(action, element.value.includes(text), "OK");
  }

  if (replace) {
    replaceTextContent(element, text);
    dispatchTextInputEvents(element, text, "insertReplacementText");
    return verified(action, textPreview(element) === text, "OK");
  }

  document.execCommand("insertText", false, text);
  dispatchTextInputEvents(element, text, "insertText");
  return verified(action, textPreview(element).includes(text), "OK");
}

function replaceTextContent(element, text) {
  const selection = typeof window.getSelection === "function" ? window.getSelection() : null;
  const range = typeof document.createRange === "function" ? document.createRange() : null;

  if (selection && range) {
    range.selectNodeContents(element);
    selection.removeAllRanges();
    selection.addRange(range);
    if (text) {
      document.execCommand("insertText", false, text);
    } else {
      document.execCommand("delete", false, null);
    }
    selection.removeAllRanges();
  } else {
    setElementText(element, text);
  }

  if (textPreview(element) !== text) {
    setElementText(element, text);
  }
}

function setElementText(element, text) {
  element.textContent = text;
  element.innerText = text;
}

function dispatchTextInputEvents(element, text, inputType) {
  element.dispatchEvent(new InputEvent("input", {
    bubbles: true,
    inputType,
    data: text
  }));
  element.dispatchEvent(new Event("change", { bubbles: true }));
}

function selectValue(action, element, value) {
  element.focus();
  if (element.tagName.toLowerCase() === "select") {
    const option = Array.from(element.options).find((candidate) => {
      return candidate.value === value || candidate.text.trim() === value.trim();
    });
    if (!option) {
      return verified(action, false, "Option not found");
    }
    element.value = option.value;
    element.dispatchEvent(new Event("change", { bubbles: true }));
    return verified(action, element.value === option.value, "OK");
  }

  return setTextLikeValue(action, element, value, true);
}

function setChecked(action, element, desired) {
  if (!("checked" in element)) {
    return verified(action, false, "Target is not checkable");
  }
  element.focus();
  if (element.checked !== desired) {
    element.click();
  }
  return verified(action, element.checked === desired, "OK");
}

function pressKey(action, element, key) {
  const normalized = normalizedKey(key);
  element.focus();
  for (const type of ["keydown", "keyup"]) {
    element.dispatchEvent(new KeyboardEvent(type, {
      key: normalized,
      code: normalized,
      bubbles: true,
      cancelable: true
    }));
  }
  return verified(action, true, "OK");
}

function verified(action, succeeded, message) {
  return { action, succeeded, message };
}

function isVisible(element) {
  const rect = element.getBoundingClientRect();
  const style = getComputedStyle(element);
  return rect.width > 0 &&
    rect.height > 0 &&
    style.visibility !== "hidden" &&
    style.display !== "none" &&
    style.pointerEvents !== "none";
}

function isEditableElement(element) {
  const role = roleFor(element);
  const tag = element.tagName.toLowerCase();
  return role === "textbox" ||
    role === "searchbox" ||
    role === "combobox" ||
    tag === "textarea" ||
    tag === "select" ||
    element.getAttribute("contenteditable") === "true";
}

function isDialogElement(element) {
  const tag = element.tagName.toLowerCase();
  return roleFor(element) === "dialog" ||
    tag === "dialog" ||
    element.getAttribute("aria-modal") === "true";
}

function hasUsefulName(element) {
  return Boolean(
    element.getAttribute("aria-label") ||
    element.getAttribute("title") ||
    element.getAttribute("placeholder") ||
    element.id ||
    element.name ||
    labelFor(element) ||
    textPreview(element)
  );
}

function roleFor(element) {
  return element.getAttribute("role") || inferredRole(element);
}

function closestElement(element, predicate) {
  let current = element;
  while (current && current.nodeType === Node.ELEMENT_NODE) {
    if (predicate(current)) {
      return current;
    }
    current = current.parentElement;
  }
  return null;
}

function inferredRole(element) {
  const tag = element.tagName.toLowerCase();
  const type = (element.getAttribute("type") || "").toLowerCase();
  if (tag === "input") {
    if (type === "checkbox") return "checkbox";
    if (type === "radio") return "radio";
    if (type === "search") return "searchbox";
    return "textbox";
  }
  if (tag === "button") return "button";
  if (tag === "a") return "link";
  if (tag === "select") return "combobox";
  if (tag === "textarea") return "textbox";
  return tag;
}

function labelFor(element) {
  const ariaLabelledBy = element.getAttribute("aria-labelledby");
  if (ariaLabelledBy) {
    const text = ariaLabelledBy.split(/\s+/)
      .map((id) => document.getElementById(id)?.innerText || "")
      .join(" ")
      .trim();
    if (text) return text;
  }

  if (element.id) {
    const label = document.querySelector(`label[for="${cssEscape(element.id)}"]`);
    if (label && label.innerText.trim()) return label.innerText.trim();
  }

  const wrappingLabel = element.closest("label");
  return wrappingLabel ? wrappingLabel.innerText.trim() : "";
}

function stableKeyFor(element) {
  const tag = element.tagName.toLowerCase();
  const candidates = [
    element.getAttribute("data-testid"),
    element.getAttribute("data-test-id"),
    element.id,
    element.name,
    element.getAttribute("aria-label"),
    labelFor(element),
    element.getAttribute("placeholder")
  ].filter(Boolean);

  return candidates.length > 0 ? `${tag}:${candidates[0]}` : domPathFor(element);
}

function domPathFor(element) {
  const parts = [];
  let current = element;
  while (current && current.nodeType === Node.ELEMENT_NODE && parts.length < 12) {
    const tag = current.tagName.toLowerCase();
    const parent = current.parentElement;
    if (!parent) {
      parts.unshift(tag);
      break;
    }
    const siblings = Array.from(parent.children).filter((child) => child.tagName === current.tagName);
    const index = siblings.indexOf(current) + 1;
    parts.unshift(`${tag}:nth-of-type(${index})`);
    current = parent;
  }
  return parts.join(" > ");
}

function iframePath() {
  try {
    if (window.top === window) return "";
    return location.href;
  } catch {
    return "cross-origin-frame";
  }
}

function nearbyText(element) {
  const parent = element.closest("fieldset, form, section, div") || element.parentElement;
  if (!parent) return [];
  return Array.from(parent.querySelectorAll("label, legend, h1, h2, h3, p, span"))
    .map((node) => node.innerText || node.textContent || "")
    .map((text) => text.replace(/\s+/g, " ").trim())
    .filter(Boolean)
    .slice(0, 8);
}

function formContext(element) {
  const form = element.closest("form");
  if (!form) return [];
  return nearbyText(form).slice(0, 8);
}

function textPreview(element) {
  return (element.innerText || element.textContent || "")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, 180);
}

function visibleTextSnippets(nodes) {
  const values = [];
  for (const node of nodes) {
    for (const text of [node.aria_label, node.label_text, node.placeholder, node.text, node.value]) {
      const cleaned = String(text || "").replace(/\s+/g, " ").trim();
      if (cleaned && !values.includes(cleaned)) {
        values.push(cleaned);
      }
    }
  }
  return values.slice(0, 80);
}

function normalizedAction(action) {
  return String(action).trim().toLowerCase().replace(/[\s-]+/g, "_");
}

function normalizedKey(key) {
  const value = String(key).trim().toLowerCase();
  if (value === "return") return "Enter";
  if (value === "escape") return "Escape";
  if (value === "delete") return "Backspace";
  if (value === "up") return "ArrowUp";
  if (value === "down") return "ArrowDown";
  if (value === "left") return "ArrowLeft";
  if (value === "right") return "ArrowRight";
  if (value === "space") return " ";
  return key;
}

function requiresTarget(actionName) {
  return !["scroll", "wait", "observe", "screenshot"].includes(actionName);
}

function scrollDelta(direction) {
  if (direction === "up") return -480;
  if (direction === "left" || direction === "right") return 0;
  return 480;
}

function delay(milliseconds) {
  return new Promise((resolve) => setTimeout(resolve, milliseconds));
}

function cssEscape(value) {
  if (window.CSS && CSS.escape) {
    return CSS.escape(value);
  }
  return String(value).replace(/"/g, "\\\"");
}

if (globalThis.__WHISPERBUBBLE_ADAPTER_TEST__) {
  globalThis.__whisperBubbleDOMAdapterTestAPI = {
    collectDOMSnapshot,
    executeDOMActions,
    executeDOMAction,
    findTarget,
    labelFor,
    snapshotNode,
    stableKeyFor
  };
}
})();
