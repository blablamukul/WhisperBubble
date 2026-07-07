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
const MAX_PAGE_CONTENT_CHARS = 7000;
const MAX_PAGE_CONTENT_BLOCKS = 90;
const READABLE_BLOCK_SELECTOR = "h1, h2, h3, h4, p, li, blockquote, figcaption";
const READABLE_FALLBACK_SELECTOR = "section, div, span";
const ACTION_STABILIZATION = {
  click: { minimumMs: 360, quietMs: 120, timeoutMs: 1600, loadingGraceMs: 900 },
  double_click: { minimumMs: 360, quietMs: 120, timeoutMs: 1600, loadingGraceMs: 900 },
  toggle: { minimumMs: 300, quietMs: 120, timeoutMs: 1400, loadingGraceMs: 800 },
  check: { minimumMs: 240, quietMs: 100, timeoutMs: 1000, loadingGraceMs: 600 },
  uncheck: { minimumMs: 240, quietMs: 100, timeoutMs: 1000, loadingGraceMs: 600 },
  select: { minimumMs: 240, quietMs: 100, timeoutMs: 1000, loadingGraceMs: 600 },
  type: { minimumMs: 160, quietMs: 80, timeoutMs: 800, loadingGraceMs: 500 },
  set_value: { minimumMs: 160, quietMs: 80, timeoutMs: 800, loadingGraceMs: 500 },
  press_key: { minimumMs: 260, quietMs: 100, timeoutMs: 1200, loadingGraceMs: 800 },
  scroll: { minimumMs: 140, quietMs: 80, timeoutMs: 700, loadingGraceMs: 400 },
  focus: { minimumMs: 120, quietMs: 80, timeoutMs: 600, loadingGraceMs: 300 }
};
const VISUAL_OVERLAY_ROOT_ID = "whisperbubble-computer-use-visual-root";
const VISUAL_OVERLAY_STYLE_ID = "whisperbubble-computer-use-visual-style";
const VISUAL_ANCHOR_FALLBACK_MARGIN = 72;
const VISUAL_COMPACT_SIZE = 34;
const VISUAL_FRAME_INSET = 8;
const VISUAL_MIN_VIEWPORT_SIZE = VISUAL_COMPACT_SIZE + VISUAL_FRAME_INSET * 2;

const visualState = {
  anchor: null,
  actorFrame: null,
  sessionLayer: null,
  actor: null,
  activeActorAnimation: null
};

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

  if (message.type === "begin_visual_session") {
    beginVisualSession();
    sendResponse({ succeeded: true, message: "OK" });
    return true;
  }

  if (message.type === "end_visual_session") {
    endVisualSession();
    sendResponse({ succeeded: true, message: "OK" });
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
    visible_text: visibleTextSnippets(nodes),
    page_content: readablePageContent()
  };
}

function readablePageContent() {
  const root = bestReadableRoot();
  const blocks = readableTextBlocks(root)
    .map((block) => normalizeText(block))
    .filter(Boolean);
  const uniqueBlocks = [];
  const seen = new Set();
  for (const block of blocks) {
    const key = block.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    uniqueBlocks.push(block);
    if (uniqueBlocks.length >= MAX_PAGE_CONTENT_BLOCKS) break;
  }

  const text = truncateAtBoundary(uniqueBlocks.join("\n\n"), MAX_PAGE_CONTENT_CHARS);
  const rawText = normalizeText(elementText(root));
  return {
    title: readableTitle(root),
    text,
    block_count: uniqueBlocks.length,
    char_count: rawText.length,
    truncated: rawText.length > text.length,
    source: root ? rootDescriptor(root) : ""
  };
}

function bestReadableRoot() {
  const candidates = [
    ...Array.from(document.querySelectorAll("article, main, [role='main'], [itemprop='articleBody']")),
    document.body
  ].filter(Boolean);

  let best = document.body;
  let bestScore = -Infinity;
  for (const candidate of candidates) {
    const score = readableRootScore(candidate);
    if (score > bestScore) {
      best = candidate;
      bestScore = score;
    }
  }
  return best;
}

function readableRootScore(element) {
  const text = normalizeText(elementText(element));
  if (!text) return -Infinity;
  const paragraphs = element.querySelectorAll("p, li, blockquote").length;
  const headings = element.querySelectorAll("h1, h2, h3").length;
  const controls = element.querySelectorAll(INTERACTIVE_SELECTOR).length;
  const tag = element.tagName.toLowerCase();
  const role = roleFor(element).toLowerCase();
  let score = Math.min(text.length, MAX_PAGE_CONTENT_CHARS) + paragraphs * 180 + headings * 120 - controls * 22;
  if (tag === "article") score += 900;
  if (tag === "main" || role === "main") score += 650;
  if (element.getAttribute("itemprop") === "articleBody") score += 900;
  return score;
}

function readableTextBlocks(root) {
  if (!root) return [];
  const elements = Array.from(root.querySelectorAll(READABLE_BLOCK_SELECTOR))
    .filter(isReadableTextElement);
  const blocks = elements.map(elementText).filter(Boolean);
  const fallbackBlocks = fallbackReadableTextBlocks(root, elements);
  if (blocks.length > 0 || fallbackBlocks.length > 0) {
    return blocks.concat(fallbackBlocks);
  }
  return [elementText(root)];
}

function isReadableTextElement(element) {
  if (!element || !isRendered(element)) return false;
  if (element.closest("nav, header, footer, aside, form, button, select, textarea")) return false;
  const text = normalizeText(elementText(element));
  if (text.length < 24 && !/^h[1-3]$/i.test(element.tagName)) return false;
  return true;
}

function fallbackReadableTextBlocks(root, primaryElements) {
  const primaryTexts = new Set(primaryElements.map((element) => normalizeText(elementText(element)).toLowerCase()));
  return Array.from(root.querySelectorAll(READABLE_FALLBACK_SELECTOR))
    .filter((element) => isFallbackReadableTextElement(element, primaryTexts))
    .map(elementText)
    .filter(Boolean);
}

function isFallbackReadableTextElement(element, primaryTexts) {
  if (!isReadableTextElement(element)) return false;
  if (element.querySelectorAll(READABLE_BLOCK_SELECTOR).length > 0) return false;

  const text = normalizeText(elementText(element));
  if (text.length < 48 || text.length > 900) return false;
  if (primaryTexts.has(text.toLowerCase())) return false;

  const childText = Array.from(element.children || [])
    .map((child) => normalizeText(elementText(child)))
    .filter(Boolean)
    .join(" ");
  if (childText.length > 0 && childText.length >= text.length * 0.9) {
    return false;
  }

  return /[.!?;:—-]/.test(text) || text.split(/\s+/).length >= 8;
}

function readableTitle(root) {
  const heading = root?.querySelectorAll ? root.querySelectorAll("h1")[0] : null;
  return normalizeText(elementText(heading) || document.title || "");
}

function rootDescriptor(root) {
  const tag = root.tagName.toLowerCase();
  const role = root.getAttribute("role");
  const itemprop = root.getAttribute("itemprop");
  return [tag, role ? `role=${role}` : "", itemprop ? `itemprop=${itemprop}` : ""]
    .filter(Boolean)
    .join(" ");
}

function normalizeText(value) {
  return String(value || "")
    .replace(/\u00a0/g, " ")
    .replace(/[ \t\f\v]+/g, " ")
    .replace(/\s*\n\s*/g, "\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

function elementText(element) {
  if (!element) return "";
  const ownText = element.innerText || element.textContent || "";
  if (ownText) return ownText;
  if (!element.children) return "";
  return Array.from(element.children)
    .map(elementText)
    .filter(Boolean)
    .join("\n");
}

function truncateAtBoundary(value, limit) {
  if (value.length <= limit) return value;
  const prefix = value.slice(0, limit);
  const boundary = Math.max(
    prefix.lastIndexOf("\n\n"),
    prefix.lastIndexOf(". "),
    prefix.lastIndexOf("! "),
    prefix.lastIndexOf("? ")
  );
  return prefix.slice(0, boundary > limit * 0.72 ? boundary + 1 : limit).trim();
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

  await visualizeDOMAction(action, element, actionName);

  const stabilization = beginActionStabilization(actionName, element);
  switch (actionName) {
    case "click":
      activateElement(element, 1);
      return completeAction(actionName, stabilization, verified(action, true, "OK"));
    case "double_click":
      activateElement(element, 2);
      return completeAction(actionName, stabilization, verified(action, true, "OK"));
    case "focus":
      element.focus();
      return completeAction(
        actionName,
        stabilization,
        verified(action, document.activeElement === element, "Focused")
      );
    case "type":
      return completeAction(
        actionName,
        stabilization,
        setTextLikeValue(action, element, (action.text || action.value || ""), false)
      );
    case "set_value":
      return completeAction(
        actionName,
        stabilization,
        setTextLikeValue(action, element, (action.text || action.value || ""), true)
      );
    case "select":
      return completeAction(
        actionName,
        stabilization,
        selectValue(action, element, action.value || action.text || "")
      );
    case "check":
      return completeAction(actionName, stabilization, setChecked(action, element, true));
    case "uncheck":
      return completeAction(actionName, stabilization, setChecked(action, element, false));
    case "toggle":
      activateElement(element, 1);
      return completeAction(actionName, stabilization, verified(action, true, "OK"));
    case "press_key":
      return completeAction(
        actionName,
        stabilization,
        pressKey(action, element || document.activeElement, action.key || "")
      );
    case "scroll":
      window.scrollBy(action.dx || 0, action.dy || scrollDelta(action.direction || ""));
      return completeAction(actionName, stabilization, verified(action, true, "OK"));
    case "wait":
    case "observe":
    case "screenshot":
      await delay(Math.min(Math.max((action.seconds || 0.4) * 1000, 50), 10000));
      return verified(action, true, "OK");
    default:
      return verified(action, false, `Unsupported DOM action: ${actionName}`);
  }
}

function activateElement(element, clickCount = 1) {
  scrollElementToActionPoint(element);
  // Autocomplete suggestion options must not steal focus from their input:
  // identity/people pickers commit relative to the focused field, and a
  // focus() on the option blurs it before the click sequence lands.
  if (!isSuggestionLikeTarget(element)) {
    focusElementForActivation(element);
  }

  for (let index = 0; index < clickCount; index += 1) {
    const detail = index + 1;
    dispatchPointerMouseSequence(element, detail);
    if (typeof element.click === "function") {
      element.click();
    } else {
      dispatchMouseLikeEvent(element, "click", actionPointForElement(element), detail);
    }
  }

  if (clickCount > 1) {
    dispatchMouseLikeEvent(element, "dblclick", actionPointForElement(element), clickCount);
  }
}

function isSuggestionLikeTarget(element) {
  if (!element || typeof element.getAttribute !== "function") {
    return false;
  }
  const role = (element.getAttribute("role") || "").toLowerCase();
  if (["option", "menuitem", "menuitemcheckbox", "menuitemradio"].includes(role)) {
    return true;
  }
  return typeof element.closest === "function"
    && Boolean(element.closest('[role="listbox"], [role="menu"]'));
}

function scrollElementToActionPoint(element) {
  if (typeof element.scrollIntoView !== "function") {
    return;
  }

  try {
    element.scrollIntoView({ block: "center", inline: "center", behavior: "instant" });
  } catch (_error) {
    try {
      element.scrollIntoView();
    } catch (_ignored) {
      // Ignore scroll failures; the DOM target was still resolved.
    }
  }
}

function focusElementForActivation(element) {
  if (typeof element.focus !== "function") {
    return;
  }

  try {
    element.focus({ preventScroll: true });
  } catch (_error) {
    element.focus();
  }
}

function dispatchPointerMouseSequence(element, detail) {
  const point = actionPointForElement(element);
  for (const type of ["pointerover", "pointerenter", "mouseover", "mouseenter"]) {
    dispatchMouseLikeEvent(element, type, point, detail);
  }
  for (const type of ["pointerdown", "mousedown", "pointerup", "mouseup"]) {
    dispatchMouseLikeEvent(element, type, point, detail);
  }
}

function dispatchMouseLikeEvent(element, type, point, detail = 1) {
  const isPointer = type.startsWith("pointer") && typeof PointerEvent === "function";
  const EventClass = isPointer ? PointerEvent : MouseEvent;
  if (typeof EventClass !== "function") {
    return true;
  }

  return element.dispatchEvent(new EventClass(type, {
    bubbles: !type.endsWith("enter"),
    cancelable: true,
    composed: true,
    view: window,
    detail,
    clientX: point.x,
    clientY: point.y,
    screenX: point.x,
    screenY: point.y,
    button: 0,
    buttons: type.endsWith("down") ? 1 : 0,
    pointerId: 1,
    pointerType: "mouse",
    isPrimary: true
  }));
}

function actionPointForElement(element) {
  const rect = element.getBoundingClientRect();
  const left = Number.isFinite(rect.left) ? rect.left : (rect.x || 0);
  const top = Number.isFinite(rect.top) ? rect.top : (rect.y || 0);
  return {
    x: Math.round(left + rect.width / 2),
    y: Math.round(top + rect.height / 2)
  };
}

async function visualizeDOMAction(action, element, actionName) {
  if (globalThis.__WHISPERBUBBLE_ADAPTER_TEST__) {
    return;
  }

  if (["wait", "observe", "screenshot", "navigate"].includes(actionName)) {
    return;
  }

  const rect = elementRect(element, action);
  if (!rect) {
    return;
  }

  const actor = beginVisualSession();
  if (!actor) {
    return;
  }

  const reduceMotion = window.matchMedia &&
    window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const kind = visualActionKind(actionName, element);
  const target = targetPointForVisual(action, rect);
  const source = visualState.actorFrame
    ? frameCenter(visualState.actorFrame)
    : visualState.anchor || fallbackVisualAnchor(rect);
  const compactDestination = visualDestinationFor(kind, rect, target);
  const finalFrame = visualActorFrameFor(kind, rect, target);
  const root = visualOverlayRoot();
  const wake = visualWake(source, compactDestination);
  root.appendChild(wake.svg);

  setActorKind(actor, kind);
  const fromFrame = visualState.actorFrame || compactFrameAt(source);
  const compactFrame = compactFrameAt(compactDestination, kind === "scroll" || kind === "drag"
    ? { width: 34, height: 48 }
    : { width: VISUAL_COMPACT_SIZE, height: VISUAL_COMPACT_SIZE });
  const duration = reduceMotion ? 120 : (kind === "text" ? 760 : 620);
  const easing = "cubic-bezier(0.2, 0, 0, 1)";
  const frames = kind === "text"
    ? [
      visualActorKeyframe(fromFrame, 0.90),
      { ...visualActorKeyframe(compactFrame, 1.04), offset: 0.58 },
      { ...visualActorKeyframe(finalFrame, 1), offset: 1 }
    ]
    : [
      visualActorKeyframe(fromFrame, 0.92),
      { ...visualActorKeyframe(compactFrame, 1.04), offset: 0.74 },
      { ...visualActorKeyframe(finalFrame, kind === "click" ? 0.92 : 1), offset: 0.90 },
      visualActorKeyframe(finalFrame, 1)
    ];

  visualState.activeActorAnimation?.cancel();
  const actorAnimation = actor.animate(frames, {
    duration,
    easing,
    fill: "forwards"
  });
  visualState.activeActorAnimation = actorAnimation;

  const wakeAnimation = wake.path.animate([
    { opacity: 0, strokeDashoffset: `${wake.length}`, filter: "blur(11px)" },
    { opacity: 0.56, strokeDashoffset: `${wake.length * 0.32}`, offset: 0.58 },
    { opacity: 0.10, strokeDashoffset: "0", filter: "blur(13px)" }
  ], {
    duration: reduceMotion ? 90 : 620,
    easing,
    fill: "forwards"
  });

  let pressTimer = null;
  if (kind === "click" || kind === "focus" || kind === "pointer") {
    pressTimer = window.setTimeout(() => actor.classList.add("is-pressing"), reduceMotion ? 20 : 470);
    window.setTimeout(() => actor.classList.remove("is-pressing"), reduceMotion ? 90 : 620);
  }

  await Promise.race([
    Promise.all([
      actorAnimation.finished.catch(() => null),
      wakeAnimation.finished.catch(() => null)
    ]),
    delay(reduceMotion ? 150 : duration + 90)
  ]);

  if (pressTimer !== null) {
    window.clearTimeout(pressTimer);
  }
  actor.classList.remove("is-pressing");
  setActorFrame(finalFrame);
  visualState.anchor = frameCenter(finalFrame);
  wake.svg.animate([
    { opacity: 1, transform: "translateY(0)" },
    { opacity: 0, transform: "translateY(-6px)" }
  ], {
    duration: reduceMotion ? 50 : 160,
    easing: "ease-in",
    fill: "forwards"
  }).finished
    .catch(() => null)
    .finally(() => wake.svg.remove());

  await delay(reduceMotion ? 20 : 80);
}

function elementRect(element, action) {
  if (element && typeof element.getBoundingClientRect === "function") {
    const rect = element.getBoundingClientRect();
    if (Number.isFinite(rect.x) &&
      Number.isFinite(rect.y) &&
      rect.width > 0 &&
      rect.height > 0) {
      return {
        x: rect.x,
        y: rect.y,
        width: rect.width,
        height: rect.height,
        left: rect.left,
        top: rect.top,
        right: rect.right,
        bottom: rect.bottom
      };
    }
  }

  const x = Number(action.x);
  const y = Number(action.y);
  if (Number.isFinite(x) && Number.isFinite(y) && (x !== 0 || y !== 0)) {
    return {
      x: x - 18,
      y: y - 18,
      width: 36,
      height: 36,
      left: x - 18,
      top: y - 18,
      right: x + 18,
      bottom: y + 18
    };
  }

  return null;
}

function visualActionKind(actionName, element) {
  if (["type", "set_value", "select"].includes(actionName)) {
    return "text";
  }
  if (actionName === "focus") {
    return isEditableElement(element) ? "text" : "focus";
  }
  if (["click", "double_click"].includes(actionName)) {
    return isEditableElement(element) ? "text" : "click";
  }
  if (actionName === "scroll") {
    return "scroll";
  }
  if (actionName === "drag") {
    return "drag";
  }
  return "pointer";
}

function targetPointForVisual(action, rect) {
  const x = Number(action.x);
  const y = Number(action.y);
  const viewport = visualViewportSize();
  if (Number.isFinite(x) && Number.isFinite(y) && (x !== 0 || y !== 0)) {
    return {
      x: clampToVisualAxis(x, 12, viewport.width),
      y: clampToVisualAxis(y, 12, viewport.height)
    };
  }
  return {
    x: clampToVisualAxis(rect.left + rect.width / 2, 12, viewport.width),
    y: clampToVisualAxis(rect.top + rect.height / 2, 12, viewport.height)
  };
}

function fallbackVisualAnchor(rect) {
  const viewport = visualViewportSize();
  const x = clampToVisualAxis(rect.left - 120, VISUAL_ANCHOR_FALLBACK_MARGIN, viewport.width);
  const y = clampToVisualAxis(rect.top - 86, VISUAL_ANCHOR_FALLBACK_MARGIN, viewport.height);
  return { x, y };
}

function visualOverlayRoot() {
  let root = document.getElementById(VISUAL_OVERLAY_ROOT_ID);
  if (!root) {
    root = document.createElement("div");
    root.id = VISUAL_OVERLAY_ROOT_ID;
    root.setAttribute("aria-hidden", "true");
    root.className = "wb-cu-visual-root";
    (document.documentElement || document.body).appendChild(root);
  }
  return root;
}

function ensureVisualOverlayStyle() {
  if (document.getElementById(VISUAL_OVERLAY_STYLE_ID)) {
    return;
  }

  const style = document.createElement("style");
  style.id = VISUAL_OVERLAY_STYLE_ID;
  style.textContent = `
    .wb-cu-visual-root {
      position: fixed;
      inset: 0;
      z-index: 2147483647;
      pointer-events: none;
      contain: layout style paint;
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif;
      -webkit-font-smoothing: antialiased;
    }

    .wb-cu-visual-root,
    .wb-cu-visual-root * {
      box-sizing: border-box;
      pointer-events: none;
    }

    .wb-cu-session-layer {
      position: fixed;
      inset: 0;
      z-index: 2147483647;
    }

    .wb-cu-wake {
      position: fixed;
      inset: 0;
      overflow: visible;
      will-change: opacity;
    }

    .wb-cu-glass-actor {
      position: fixed;
      left: 0;
      top: 0;
      width: ${VISUAL_COMPACT_SIZE}px;
      height: ${VISUAL_COMPACT_SIZE}px;
      overflow: hidden;
      border-radius: 999px;
      opacity: 0;
      background: rgba(255, 255, 255, 0.080);
      -webkit-backdrop-filter: blur(24px) saturate(1.65) contrast(1.04);
      backdrop-filter: blur(24px) saturate(1.65) contrast(1.04);
      box-shadow:
        inset 0 0 0 1px rgba(255, 255, 255, 0.27),
        inset 0 1px 1px rgba(255, 255, 255, 0.34),
        inset 0 -14px 22px rgba(255, 255, 255, 0.045),
        0 17px 38px rgba(0, 0, 0, 0.18),
        0 2px 7px rgba(255, 255, 255, 0.10);
      transform-origin: top left;
      will-change: transform, width, height, border-radius, opacity;
    }

    .wb-cu-glass-body,
    .wb-cu-glass-bloom,
    .wb-cu-glass-highlight,
    .wb-cu-glass-lens,
    .wb-cu-text-interior,
    .wb-cu-click-contact,
    .wb-cu-motion-bars {
      position: absolute;
      inset: 0;
    }

    .wb-cu-glass-body {
      animation: wb-cu-glass-drift 4.8s ease-in-out infinite alternate;
      transform-origin: center;
    }

    .wb-cu-glass-bloom {
      background:
        radial-gradient(ellipse at 28% 21%, rgba(255, 255, 255, 0.26), rgba(255, 255, 255, 0) 52%),
        radial-gradient(ellipse at 62% 72%, rgba(255, 255, 255, 0.10), rgba(255, 255, 255, 0) 46%);
      mix-blend-mode: plus-lighter;
    }

    .wb-cu-glass-highlight {
      left: 19%;
      top: 18%;
      width: min(22%, 20px);
      height: min(8%, 7px);
      border-radius: 999px;
      background: rgba(255, 255, 255, 0.62);
      filter: blur(0.35px);
      transform: rotate(-28deg);
      transform-origin: center;
      mix-blend-mode: plus-lighter;
    }

    .wb-cu-glass-lens {
      left: auto;
      right: 24%;
      top: 46%;
      width: min(16%, 12px);
      height: min(16%, 12px);
      border-radius: 999px;
      background: rgba(255, 255, 255, 0.30);
      filter: blur(0.25px);
      mix-blend-mode: plus-lighter;
    }

    .wb-cu-text-interior {
      inset: 8px 12px;
      opacity: 0;
      border-radius: inherit;
      box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.10);
      transition: opacity 160ms ease-out;
    }

    .wb-cu-glass-actor[data-kind="text"] .wb-cu-text-interior {
      opacity: 1;
    }

    .wb-cu-text-caret {
      position: absolute;
      left: clamp(8px, 7%, 18px);
      top: 50%;
      width: 1.6px;
      height: calc(100% - 16px);
      min-height: 15px;
      border-radius: 999px;
      background: rgba(255, 255, 255, 0.60);
      filter: blur(0.15px);
      transform: translateY(-50%);
      animation: wb-cu-caret 620ms ease-in-out infinite alternate;
    }

    .wb-cu-text-sheen {
      position: absolute;
      left: 22%;
      top: 50%;
      width: 28%;
      height: 12%;
      min-height: 2px;
      border-radius: 999px;
      background: linear-gradient(90deg, rgba(255, 255, 255, 0), rgba(255, 255, 255, 0.20), rgba(255, 255, 255, 0));
      transform: translateY(-50%);
      animation: wb-cu-text-sheen 1.15s cubic-bezier(0.2, 0, 0, 1) infinite;
    }

    .wb-cu-click-contact {
      inset: 18%;
      opacity: 0;
      border-radius: 999px;
      background: radial-gradient(ellipse at 50% 58%, rgba(0, 0, 0, 0.14), rgba(0, 0, 0, 0) 68%);
      filter: blur(3px);
      mix-blend-mode: multiply;
      transition: opacity 110ms ease-out, transform 110ms ease-out;
      transform: translateY(3px) scale(0.62);
    }

    .wb-cu-glass-actor.is-pressing .wb-cu-click-contact {
      opacity: 1;
      transform: translateY(4px) scale(1);
    }

    .wb-cu-motion-bars {
      display: grid;
      place-items: center;
      gap: 5px;
      opacity: 0;
      transition: opacity 160ms ease-out;
    }

    .wb-cu-glass-actor[data-kind="scroll"] .wb-cu-motion-bars,
    .wb-cu-glass-actor[data-kind="drag"] .wb-cu-motion-bars {
      opacity: 1;
    }

    .wb-cu-motion-bars span {
      display: block;
      width: 2px;
      height: 10px;
      border-radius: 999px;
      background: rgba(255, 255, 255, 0.46);
      filter: blur(0.15px);
    }

    .wb-cu-glass-actor[data-kind="drag"] .wb-cu-motion-bars {
      transform: rotate(-32deg);
    }

    @keyframes wb-cu-caret {
      from { opacity: 0.28; }
      to { opacity: 1; }
    }

    @keyframes wb-cu-glass-drift {
      from { transform: translate3d(-2px, -3px, 0) scale(1.012); }
      to { transform: translate3d(3px, 2px, 0) scale(0.992); }
    }

    @keyframes wb-cu-text-sheen {
      from { transform: translate(-28%, -50%); opacity: 0; }
      38% { opacity: 1; }
      to { transform: translate(185%, -50%); opacity: 0; }
    }

    @media (prefers-reduced-motion: reduce) {
      .wb-cu-glass-body,
      .wb-cu-text-caret,
      .wb-cu-text-sheen {
        animation-duration: 1ms;
      }
    }
  `;
  (document.head || document.documentElement).appendChild(style);
}

function beginVisualSession() {
  if (globalThis.__WHISPERBUBBLE_ADAPTER_TEST__) {
    return null;
  }

  ensureVisualOverlayStyle();
  const root = visualOverlayRoot();
  let created = false;
  if (!visualState.sessionLayer || !visualState.actor || !visualState.sessionLayer.isConnected) {
    const layer = document.createElement("div");
    layer.className = "wb-cu-session-layer";
    const actor = visualGlassActor();
    layer.appendChild(actor);
    root.appendChild(layer);
    visualState.sessionLayer = layer;
    visualState.actor = actor;
    created = true;
  }

  const anchor = visualState.anchor || initialVisualAnchor();
  if (!visualState.actorFrame) {
    setActorFrame(compactFrameAt(anchor), { opacity: 0.96 });
  }
  if (created) {
    visualState.actor.animate([
      { opacity: 0, filter: "blur(3px)" },
      { opacity: 0.96, filter: "blur(0)" }
    ], {
      duration: 180,
      easing: "cubic-bezier(0.2, 0, 0, 1)",
      fill: "forwards"
    }).finished.catch(() => null);
  } else {
    visualState.actor.style.opacity = "0.96";
    visualState.actor.style.filter = "blur(0)";
  }
  visualState.anchor = frameCenter(visualState.actorFrame);
  return visualState.actor;
}

function endVisualSession() {
  visualState.activeActorAnimation?.cancel();
  visualState.activeActorAnimation = null;
  const layer = visualState.sessionLayer;
  if (!layer) {
    visualState.anchor = null;
    visualState.actorFrame = null;
    return;
  }

  layer.animate([
    { opacity: 1, transform: "translateY(0)", filter: "blur(0)" },
    { opacity: 0, transform: "translateY(-8px)", filter: "blur(4px)" }
  ], {
    duration: 160,
    easing: "ease-in",
    fill: "forwards"
  }).finished
    .catch(() => null)
    .finally(() => {
      if (visualState.sessionLayer === layer) {
        layer.remove();
        visualState.sessionLayer = null;
        visualState.actor = null;
        visualState.actorFrame = null;
        visualState.anchor = null;
      }
    });
}

function visualGlassActor() {
  const actor = document.createElement("div");
  actor.className = "wb-cu-glass-actor";
  actor.dataset.kind = "pointer";

  const body = document.createElement("div");
  body.className = "wb-cu-glass-body";

  const bloom = document.createElement("div");
  bloom.className = "wb-cu-glass-bloom";
  const highlight = document.createElement("div");
  highlight.className = "wb-cu-glass-highlight";
  const lens = document.createElement("div");
  lens.className = "wb-cu-glass-lens";

  const textInterior = document.createElement("div");
  textInterior.className = "wb-cu-text-interior";
  const caret = document.createElement("span");
  caret.className = "wb-cu-text-caret";
  const sheen = document.createElement("span");
  sheen.className = "wb-cu-text-sheen";
  textInterior.append(caret, sheen);

  const contact = document.createElement("div");
  contact.className = "wb-cu-click-contact";

  const motion = document.createElement("div");
  motion.className = "wb-cu-motion-bars";
  motion.append(document.createElement("span"), document.createElement("span"));

  body.append(bloom, highlight, lens, textInterior, contact, motion);
  actor.appendChild(body);
  return actor;
}

function initialVisualAnchor() {
  const viewport = visualViewportSize();
  const active = document.activeElement;
  if (active && typeof active.getBoundingClientRect === "function" && active !== document.body) {
    const rect = active.getBoundingClientRect();
    if (rect.width > 0 && rect.height > 0 && isInViewport(rect)) {
      return {
        x: clampToVisualAxis(rect.left + rect.width / 2, 32, viewport.width),
        y: clampToVisualAxis(rect.top + rect.height / 2, 32, viewport.height)
      };
    }
  }

  return {
    x: clampToVisualAxis(viewport.width - 88, 42, viewport.width),
    y: clampToVisualAxis(86, 42, viewport.height)
  };
}

function setActorKind(actor, kind) {
  actor.dataset.kind = kind;
}

function setActorFrame(frame, options = {}) {
  const boundedFrame = boundedVisualFrame(frame);
  const actor = visualState.actor;
  if (!actor) {
    visualState.actorFrame = boundedFrame;
    return;
  }

  visualState.actorFrame = boundedFrame;
  actor.style.width = `${boundedFrame.width}px`;
  actor.style.height = `${boundedFrame.height}px`;
  actor.style.borderRadius = `${boundedFrame.radius}px`;
  actor.style.transform = `translate(${boundedFrame.left}px, ${boundedFrame.top}px) scale(${positiveNumber(options.scale, 1)})`;
  actor.style.opacity = `${options.opacity ?? 0.96}`;
}

function visualActorKeyframe(frame, scale = 1) {
  const boundedFrame = boundedVisualFrame(frame);
  return {
    width: `${boundedFrame.width}px`,
    height: `${boundedFrame.height}px`,
    borderRadius: `${boundedFrame.radius}px`,
    opacity: 0.96,
    transform: `translate(${boundedFrame.left}px, ${boundedFrame.top}px) scale(${positiveNumber(scale, 1)})`
  };
}

function compactFrameAt(point, size = { width: VISUAL_COMPACT_SIZE, height: VISUAL_COMPACT_SIZE }) {
  return boundedVisualFrame({
    left: point.x - size.width / 2,
    top: point.y - size.height / 2,
    width: size.width,
    height: size.height,
    radius: Math.min(size.width, size.height) / 2
  });
}

function visualDestinationFor(kind, rect, target) {
  const viewport = visualViewportSize();
  if (kind === "text") {
    return {
      x: clampToVisualAxis(rect.left + rect.width / 2, 24, viewport.width),
      y: clampToVisualAxis(rect.top + rect.height / 2, 24, viewport.height)
    };
  }

  if (kind === "scroll" || kind === "drag") {
    return {
      x: clampToVisualAxis(target.x, 24, viewport.width),
      y: clampToVisualAxis(target.y - 6, 24, viewport.height)
    };
  }

  return {
    x: clampToVisualAxis(target.x, 24, viewport.width),
    y: clampToVisualAxis(target.y, 24, viewport.height)
  };
}

function visualActorFrameFor(kind, rect, target) {
  if (kind === "text") {
    const width = Math.max(rect.width + 20, 54);
    const height = Math.max(rect.height + 16, 38);
    return boundedVisualFrame({
      left: rect.left + rect.width / 2 - width / 2,
      top: rect.top + rect.height / 2 - height / 2,
      width,
      height,
      radius: Math.min(Math.max(height / 2, 16), 28)
    });
  }

  if (kind === "scroll" || kind === "drag") {
    return compactFrameAt(target, { width: 34, height: 48 });
  }

  return compactFrameAt(target);
}

function boundedVisualFrame(frame) {
  const viewport = visualViewportSize();
  const requestedWidth = positiveNumber(frame.width, VISUAL_COMPACT_SIZE);
  const requestedHeight = positiveNumber(frame.height, VISUAL_COMPACT_SIZE);
  const maxWidth = Math.max(1, viewport.width - VISUAL_FRAME_INSET * 2);
  const maxHeight = Math.max(1, viewport.height - VISUAL_FRAME_INSET * 2);
  const width = Math.min(requestedWidth, maxWidth);
  const height = Math.min(requestedHeight, maxHeight);
  const maxRadius = Math.max(1, Math.min(width, height) / 2);
  const radius = Math.min(positiveNumber(frame.radius, maxRadius), maxRadius);
  const centerX = finiteNumber(frame.left, 0) + requestedWidth / 2;
  const centerY = finiteNumber(frame.top, 0) + requestedHeight / 2;
  return {
    left: clampToVisualAxis(centerX, VISUAL_FRAME_INSET + width / 2, viewport.width) - width / 2,
    top: clampToVisualAxis(centerY, VISUAL_FRAME_INSET + height / 2, viewport.height) - height / 2,
    width,
    height,
    radius
  };
}

function frameCenter(frame) {
  return {
    x: frame.left + frame.width / 2,
    y: frame.top + frame.height / 2
  };
}

function visualWake(source, target) {
  const viewport = visualViewportSize();
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.classList.add("wb-cu-wake");
  svg.setAttribute("width", "100vw");
  svg.setAttribute("height", "100vh");
  svg.setAttribute("viewBox", `0 0 ${viewport.width} ${viewport.height}`);

  const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
  const distanceValue = distance(source, target);
  const side = target.x >= source.x ? 1 : -1;
  const control = {
    x: (source.x + target.x) / 2 + side * Math.min(Math.max(distanceValue * 0.08, 18), 76),
    y: Math.min(source.y, target.y) - Math.min(Math.max(distanceValue * 0.18, 42), 128)
  };
  path.setAttribute("d", `M ${source.x} ${source.y} Q ${control.x} ${control.y} ${target.x} ${target.y}`);
  path.setAttribute("fill", "none");
  path.setAttribute("stroke", "rgba(255, 255, 255, 0.18)");
  path.setAttribute("stroke-width", "14");
  path.setAttribute("stroke-linecap", "round");
  path.setAttribute("stroke-linejoin", "round");
  path.setAttribute("opacity", "0");
  svg.appendChild(path);

  const length = Math.max(1, path.getTotalLength ? path.getTotalLength() : distance(source, target));
  path.style.strokeDasharray = String(length);
  path.style.strokeDashoffset = String(length);
  return { svg, path, length };
}

function distance(left, right) {
  return Math.hypot(left.x - right.x, left.y - right.y);
}

function visualViewportSize() {
  return {
    width: Math.max(positiveNumber(window.innerWidth, 0), VISUAL_MIN_VIEWPORT_SIZE),
    height: Math.max(positiveNumber(window.innerHeight, 0), VISUAL_MIN_VIEWPORT_SIZE)
  };
}

function positiveNumber(value, fallback) {
  const number = Number(value);
  if (Number.isFinite(number) && number > 0) {
    return number;
  }
  return fallback;
}

function finiteNumber(value, fallback) {
  const number = Number(value);
  if (Number.isFinite(number)) {
    return number;
  }
  return fallback;
}

function clampToVisualAxis(value, requestedMargin, axisLength) {
  const axis = positiveNumber(axisLength, VISUAL_MIN_VIEWPORT_SIZE);
  const margin = Math.min(
    Math.max(0, positiveNumber(requestedMargin, 0)),
    Math.max(0, axis / 2)
  );
  const min = margin;
  const max = Math.max(min, axis - margin);
  return clamp(finiteNumber(value, min), min, max);
}

function clamp(value, min, max) {
  return Math.min(Math.max(value, min), max);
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
  const stableKey = action.stable_key || action.node_key || "";
  const domPath = action.dom_path || "";
  if (!stableKey && !domPath) {
    return null;
  }

  const candidates = Array.from(document.querySelectorAll(INTERACTIVE_SELECTOR));
  const visibleCandidates = candidates.filter(isVisible);

  if (stableKey) {
    const exact = visibleCandidates.find((element) => stableKeyFor(element) === stableKey)
      || candidates.find((element) => stableKeyFor(element) === stableKey);
    if (exact) {
      return exact;
    }
  }

  if (domPath) {
    if (typeof document.querySelector === "function") {
      let direct = null;
      try {
        direct = document.querySelector(domPath);
      } catch (_error) {
        direct = null;
      }
      if (direct) {
        return direct;
      }
    }
    const byPath = candidates.find((element) => domPathFor(element) === domPath);
    if (byPath) {
      return byPath;
    }
  }

  // Re-rendering pages regenerate ids/test ids, which changes the exact
  // stable key even though the control is still present (Google Flights does
  // this on every form state change). Match a fresh visible instance by
  // accessible name before reporting the target missing.
  return findTargetByAccessibleName(action, visibleCandidates);
}

function findTargetByAccessibleName(action, visibleCandidates) {
  const wantedNames = [];
  const stableKey = String(action.stable_key || action.node_key || "");
  const separatorIndex = stableKey.indexOf(":");
  if (separatorIndex > 0 && separatorIndex < stableKey.length - 1) {
    wantedNames.push(stableKey.slice(separatorIndex + 1).trim().toLowerCase());
  }
  const label = String(action.label || "").trim().toLowerCase();
  if (label) {
    wantedNames.push(label);
  }
  const usableNames = wantedNames.filter((name) => name.length > 1);
  if (usableNames.length === 0) {
    return null;
  }

  const nameMatches = (name, wanted) =>
    name === wanted || name.includes(wanted) || wanted.includes(name);

  return visibleCandidates.find((element) => {
    const names = [
      element.getAttribute("aria-label"),
      labelFor(element),
      element.getAttribute("placeholder"),
      element.getAttribute("title"),
      textPreview(element)
    ]
      .filter(Boolean)
      .map((value) => String(value).trim().toLowerCase())
      .filter((value) => value.length > 1);
    return usableNames.some((wanted) => names.some((name) => nameMatches(name, wanted)));
  }) || null;
}

function setTextLikeValue(action, element, text, replace) {
  focusTextLikeTarget(element);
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

  const commandSucceeded = document.execCommand("insertText", false, text);
  dispatchTextInputEvents(element, text, "insertText");
  const textWasReflected = textPreview(element).includes(text);
  if (textWasReflected || acceptedRichEditorInsertion(element, commandSucceeded)) {
    return verified(action, true, "OK");
  }
  return verified(action, false, "Text insertion was not reflected by the editable target");
}

function focusTextLikeTarget(element) {
  if (isEditableElement(element) && !("value" in element)) {
    activateElement(element, 1);
    return;
  }

  if (typeof element.focus === "function") {
    element.focus();
  }
}

function acceptedRichEditorInsertion(element, commandSucceeded) {
  if (!commandSucceeded || !isEditableElement(element)) {
    return false;
  }

  const active = document.activeElement;
  return active === element ||
    Boolean(active && typeof element.contains === "function" && element.contains(active)) ||
    Boolean(active && typeof active.contains === "function" && active.contains(element));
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
  const tagName = element.tagName.toLowerCase();
  if (tagName !== "select" && !String(value || "").trim()) {
    return verified(action, false, "Select value is missing");
  }

  element.focus();
  if (tagName === "select") {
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
    activateElement(element, 1);
  }
  return verified(action, element.checked === desired, "OK");
}

function pressKey(action, element, key) {
  if (!element || typeof element.dispatchEvent !== "function") {
    return verified(action, false, "No active DOM target for key press");
  }
  const normalized = normalizedKey(key);
  if (typeof element.focus === "function") {
    element.focus();
  }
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

function beginActionStabilization(actionName, target) {
  const config = ACTION_STABILIZATION[actionName];
  if (!config) {
    return null;
  }

  const state = {
    config,
    target,
    startedAt: Date.now(),
    lastChangeAt: Date.now(),
    lastSignature: stabilizationSignature(target),
    observer: null
  };

  if (typeof MutationObserver === "function") {
    try {
      state.observer = new MutationObserver(() => {
        state.lastChangeAt = Date.now();
      });
      state.observer.observe(document.documentElement || document.body || document, {
        subtree: true,
        childList: true,
        attributes: true,
        characterData: true
      });
    } catch (_error) {
      state.observer = null;
    }
  }

  return state;
}

async function completeAction(_actionName, stabilization, result) {
  try {
    if (result.succeeded && stabilization) {
      await waitForActionStabilization(stabilization);
    }
    return result;
  } finally {
    if (stabilization?.observer) {
      stabilization.observer.disconnect();
    }
  }
}

async function waitForActionStabilization(state) {
  await delay(0);

  const { config } = state;
  while (Date.now() - state.startedAt < config.timeoutMs) {
    const now = Date.now();
    const signature = stabilizationSignature(state.target);
    if (signature !== state.lastSignature) {
      state.lastSignature = signature;
      state.lastChangeAt = now;
    }

    const elapsed = now - state.startedAt;
    const quietElapsed = now - state.lastChangeAt;
    const loading = document.readyState !== "complete" && elapsed < config.loadingGraceMs;
    if (elapsed >= config.minimumMs && quietElapsed >= config.quietMs && !loading) {
      break;
    }

    await delay(40);
  }
}

function stabilizationSignature(target) {
  const active = document.activeElement ? `${stableKeyFor(document.activeElement)}:${domPathFor(document.activeElement)}` : "";
  const interactiveCount = Array.from(document.querySelectorAll(INTERACTIVE_SELECTOR)).length;
  return [
    location.href,
    document.readyState,
    active,
    targetState(target),
    menuLikeElementCount(),
    interactiveCount,
    window.scrollX,
    window.scrollY
  ].join("|");
}

function targetState(element) {
  if (!element) {
    return "no-target";
  }

  const rect = typeof element.getBoundingClientRect === "function"
    ? element.getBoundingClientRect()
    : { x: 0, y: 0, width: 0, height: 0 };
  return [
    isElementConnected(element) ? "connected" : "detached",
    Boolean(element.disabled || element.getAttribute("aria-disabled") === "true"),
    Boolean(element.checked),
    Boolean(element.selected),
    "value" in element ? String(element.value || "") : textPreview(element),
    Math.round(rect.x || 0),
    Math.round(rect.y || 0),
    Math.round(rect.width || 0),
    Math.round(rect.height || 0)
  ].join(":");
}

function isElementConnected(element) {
  if (!element) {
    return false;
  }
  if (typeof element.isConnected === "boolean") {
    return element.isConnected;
  }
  if (element === document.body || element === document.documentElement) {
    return true;
  }

  let current = element.parentElement;
  while (current) {
    if (current === document.body || current === document.documentElement) {
      return true;
    }
    current = current.parentElement;
  }
  return false;
}

function menuLikeElementCount() {
  const roleNodes = Array.from(document.querySelectorAll("[role]"));
  const roleCount = roleNodes.filter((element) => {
    const role = roleFor(element).toLowerCase();
    return ["dialog", "menu", "menuitem", "listbox", "option"].includes(role) ||
      element.getAttribute("aria-modal") === "true";
  }).length;
  return roleCount + Array.from(document.querySelectorAll("dialog")).length;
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

function isRendered(element) {
  const style = getComputedStyle(element);
  return style.visibility !== "hidden" && style.display !== "none";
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
  return !["press_key", "scroll", "wait", "observe", "screenshot"].includes(actionName);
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
    boundedVisualFrame,
    collectDOMSnapshot,
    executeDOMActions,
    executeDOMAction,
    findTarget,
    labelFor,
    snapshotNode,
    stableKeyFor,
    visualActorKeyframe
  };
}
})();
