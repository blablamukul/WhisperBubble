import assert from "node:assert/strict";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

const contentScriptURL = pathToFileURL(new URL("../contentScript.js", import.meta.url).pathname).href;

class FakeEvent {
  constructor(type, options = {}) {
    this.type = type;
    this.bubbles = Boolean(options.bubbles);
    this.cancelable = Boolean(options.cancelable);
    this.composed = Boolean(options.composed);
    this.defaultPrevented = false;
  }

  preventDefault() {
    if (this.cancelable) {
      this.defaultPrevented = true;
    }
  }
}

class FakeInputEvent extends FakeEvent {
  constructor(type, options = {}) {
    super(type, options);
    this.inputType = options.inputType || "";
    this.data = options.data || "";
  }
}

class FakeKeyboardEvent extends FakeEvent {
  constructor(type, options = {}) {
    super(type, options);
    this.key = options.key || "";
    this.code = options.code || "";
  }
}

class FakeMouseEvent extends FakeEvent {
  constructor(type, options = {}) {
    super(type, options);
    this.view = options.view || null;
    this.detail = options.detail || 0;
    this.clientX = options.clientX || 0;
    this.clientY = options.clientY || 0;
    this.screenX = options.screenX || 0;
    this.screenY = options.screenY || 0;
    this.button = options.button || 0;
    this.buttons = options.buttons || 0;
  }
}

class FakePointerEvent extends FakeMouseEvent {
  constructor(type, options = {}) {
    super(type, options);
    this.pointerId = options.pointerId || 0;
    this.pointerType = options.pointerType || "";
    this.isPrimary = Boolean(options.isPrimary);
  }
}

class FakeElement {
  constructor(tagName, attributes = {}, options = {}) {
    this.tagName = tagName.toUpperCase();
    this.attributes = { ...attributes };
    this.children = [];
    this.parentElement = null;
    this.nodeType = 1;
    this.ownerDocument = null;
    this.innerText = options.innerText || "";
    this.textContent = options.textContent ?? this.innerText;
    this.value = options.value || "";
    this.checked = Boolean(options.checked);
    this.selected = Boolean(options.selected);
    this.disabled = Boolean(options.disabled);
    this.readOnly = Boolean(options.readOnly);
    this.required = Boolean(options.required);
    this.clicked = false;
    this.events = [];
    this.rect = options.rect || { x: 10, y: 20, width: 120, height: 32 };
    this.style = {
      visibility: options.visibility || "visible",
      display: options.display || "block",
      pointerEvents: options.pointerEvents || "auto"
    };
    this.options = options.options || [];
    this.onClick = options.onClick || null;
    this.onEvent = options.onEvent || null;
  }

  get id() {
    return this.attributes.id || "";
  }

  get name() {
    return this.attributes.name || "";
  }

  append(...children) {
    for (const child of children) {
      child.parentElement = this;
      child.ownerDocument = this.ownerDocument;
      this.children.push(child);
      if (this.ownerDocument) {
        this.ownerDocument.attach(child);
      }
    }
  }

  getAttribute(name) {
    return this.attributes[name] ?? null;
  }

  setAttribute(name, value) {
    this.attributes[name] = String(value);
  }

  getBoundingClientRect() {
    return this.rect;
  }

  focus() {
    if (this.ownerDocument) {
      this.ownerDocument.activeElement = this;
    }
  }

  click() {
    this.clicked = true;
    if ("checked" in this && this.tagName === "INPUT") {
      const type = String(this.getAttribute("type") || "").toLowerCase();
      if (type === "checkbox") {
        this.checked = !this.checked;
      }
    }
    if (this.onClick) {
      this.onClick(this);
    }
  }

  dispatchEvent(event) {
    this.events.push(event);
    if (this.onEvent) {
      this.onEvent(event, this);
    }
    return true;
  }

  remove() {
    if (this.parentElement) {
      this.parentElement.children = this.parentElement.children.filter((child) => child !== this);
      this.parentElement = null;
    }
    if (this.ownerDocument) {
      this.ownerDocument.detach(this);
    }
  }

  closest(selectorList) {
    let current = this;
    const selectors = selectorList.split(",").map((selector) => selector.trim().toLowerCase());
    while (current) {
      const tag = current.tagName.toLowerCase();
      if (selectors.includes(tag)) {
        return current;
      }
      current = current.parentElement;
    }
    return null;
  }

  querySelectorAll(selectorList) {
    return this.ownerDocument.querySelectorAll(selectorList, this);
  }
}

class FakeDocument {
  constructor() {
    this.elements = [];
    this.activeElement = null;
    this.readyState = "complete";
    this.title = "Fixture Form";
    this.body = new FakeElement("body");
    this.body.ownerDocument = this;
    this.attach(this.body);
  }

  attach(element) {
    element.ownerDocument = this;
    if (!this.elements.includes(element)) {
      this.elements.push(element);
    }
    for (const child of element.children) {
      this.attach(child);
    }
  }

  detach(element) {
    this.elements = this.elements.filter((candidate) => candidate !== element);
    for (const child of element.children) {
      this.detach(child);
    }
  }

  getElementById(id) {
    return this.elements.find((element) => element.id === id) || null;
  }

  querySelector(selector) {
    return this.querySelectorAll(selector)[0] || null;
  }

  querySelectorAll(selectorList, root = null) {
    const candidates = root ? descendantsOf(root) : this.elements;
    const selectors = selectorList.split(",").map((selector) => selector.trim());
    return candidates.filter((element) => selectors.some((selector) => matchesSelector(element, selector)));
  }

  execCommand(command, _showUI, value) {
    if (command === "insertText" && this.activeElement) {
      this.activeElement.textContent += value;
      this.activeElement.innerText += value;
      return true;
    }
    return false;
  }
}

function descendantsOf(root) {
  const result = [];
  const visit = (node) => {
    for (const child of node.children) {
      result.push(child);
      visit(child);
    }
  };
  visit(root);
  return result;
}

function matchesSelector(element, selector) {
  if (selector === "[role]") return Boolean(element.getAttribute("role"));
  if (selector === "[contenteditable='true']") return element.getAttribute("contenteditable") === "true";
  if (selector === "[tabindex]:not([tabindex='-1'])") {
    const value = element.getAttribute("tabindex");
    return value !== null && value !== "-1";
  }
  if (selector === "a[href]") return element.tagName === "A" && Boolean(element.getAttribute("href"));
  if (selector.startsWith("label[for=\"")) {
    const id = selector.slice("label[for=\"".length, -2);
    return element.tagName === "LABEL" && element.getAttribute("for") === id;
  }
  return element.tagName.toLowerCase() === selector.toLowerCase();
}

async function loadAdapter(document) {
  globalThis.__whisperBubbleBrowserAdapterLoaded = false;
  globalThis.__WHISPERBUBBLE_ADAPTER_TEST__ = true;
  globalThis.Node = { ELEMENT_NODE: 1 };
  globalThis.Event = FakeEvent;
  globalThis.InputEvent = FakeInputEvent;
  globalThis.KeyboardEvent = FakeKeyboardEvent;
  globalThis.MouseEvent = FakeMouseEvent;
  globalThis.PointerEvent = FakePointerEvent;
  globalThis.location = { href: "https://example.test/form" };
  globalThis.window = {
    CSS: { escape: (value) => String(value).replace(/"/g, "\\\"") },
    innerWidth: 1280,
    innerHeight: 720,
    scrollX: 5,
    scrollY: 7,
    devicePixelRatio: 2,
    top: null,
    scrollBy(dx, dy) {
      this.scrollX += dx;
      this.scrollY += dy;
    }
  };
  globalThis.window.top = globalThis.window;
  globalThis.CSS = globalThis.window.CSS;
  globalThis.document = document;
  globalThis.getComputedStyle = (element) => element.style;
  globalThis.chrome = {
    runtime: {
      onMessage: {
        addListener(listener) {
          globalThis.__whisperBubbleMessageListener = listener;
        }
      }
    }
  };

  await import(`${contentScriptURL}?cacheBust=${Date.now()}-${Math.random()}`);
  return globalThis.__whisperBubbleDOMAdapterTestAPI;
}

function fixtureDocument() {
  const document = new FakeDocument();
  const form = new FakeElement("form");
  const title = new FakeElement("h2", {}, { innerText: "Checkout" });
  const nameLabel = new FakeElement("label", { for: "fullName" }, { innerText: "Full name" });
  const nameInput = new FakeElement("input", { id: "fullName", name: "customer_name", placeholder: "Name" });
  const messageBody = new FakeElement(
    "div",
    { "aria-label": "Message Body", contenteditable: "true", role: "textbox" },
    { innerText: "Old draft" }
  );
  delete messageBody.value;
  const hiddenButton = new FakeElement("button", {}, {
    innerText: "Hidden",
    display: "none"
  });
  const newsletter = new FakeElement("input", { id: "newsletter", type: "checkbox", "aria-label": "Newsletter" });
  const country = new FakeElement("select", { id: "country" }, {
    options: [
      { value: "us", text: "United States" },
      { value: "in", text: "India" }
    ]
  });
  form.ownerDocument = document;
  form.append(title, nameLabel, nameInput, messageBody, hiddenButton, newsletter, country);
  document.body.append(form);
  document.attach(document.body);
  return { document, nameInput, messageBody, hiddenButton, newsletter, country };
}

test("collectDOMSnapshot extracts labels, form context, stable keys, and filters hidden controls", async () => {
  const { document, nameInput, hiddenButton } = fixtureDocument();
  const adapter = await loadAdapter(document);

  const snapshot = adapter.collectDOMSnapshot();
  const nameNode = snapshot.nodes.find((node) => node.stable_key === "input:fullName");

  assert.ok(nameNode);
  assert.equal(nameNode.label_text, "Full name");
  assert.equal(nameNode.placeholder, "Name");
  assert.equal(nameNode.role, "textbox");
  assert.deepEqual(nameNode.form_context, ["Checkout", "Full name"]);
  assert.equal(snapshot.page.url, "https://example.test/form");
  assert.equal(snapshot.page.viewport.device_scale_factor, 2);
  assert.equal(snapshot.nodes.some((node) => node.text === hiddenButton.innerText), false);
  assert.equal(adapter.findTarget({ stable_key: "input:fullName" }), nameInput);
});

test("findTarget falls back to accessible name when the stable key was regenerated", async () => {
  const document = new FakeDocument();
  const destination = new FakeElement("input", { id: "c99", placeholder: "Where to?" });
  document.body.append(destination);
  const adapter = await loadAdapter(document);

  // The page re-rendered and regenerated the element id (Google Flights does
  // this on every form state change), so the recorded stable key no longer
  // matches anything. The accessible-name fallback must find the fresh
  // instance instead of reporting "DOM target not found".
  const found = adapter.findTarget({
    stable_key: "input:c42",
    dom_path: "div:nth-of-type(9) > input:nth-of-type(1)",
    label: "Where to"
  });

  assert.equal(found, destination);
});

test("findTarget accessible-name fallback ignores hidden duplicates", async () => {
  const document = new FakeDocument();
  const hidden = new FakeElement("input", { placeholder: "Where to?" }, { display: "none" });
  document.body.append(hidden);
  const adapter = await loadAdapter(document);

  assert.equal(
    adapter.findTarget({ stable_key: "input:gone", label: "Where to" }),
    null
  );
});

test("collectDOMSnapshot prioritizes visible dialog fields over earlier page noise", async () => {
  const document = new FakeDocument();
  for (let index = 0; index < 260; index += 1) {
    document.body.append(new FakeElement("a", { href: `#row-${index}`, "aria-label": `Inbox row ${index}` }, {
      innerText: `Inbox row ${index}`
    }));
  }

  const dialog = new FakeElement("div", { role: "dialog", "aria-label": "Compose: New Message" });
  const subject = new FakeElement("input", { name: "subjectbox", "aria-label": "Subject" });
  const messageBody = new FakeElement(
    "div",
    { role: "textbox", "aria-label": "Message Body", contenteditable: "true" }
  );
  delete messageBody.value;
  document.body.append(dialog);
  dialog.append(subject, messageBody);

  const adapter = await loadAdapter(document);
  const snapshot = adapter.collectDOMSnapshot();

  assert.equal(snapshot.nodes.length, 240);
  assert.ok(snapshot.nodes.some((node) => node.stable_key === "input:subjectbox"));
  assert.ok(snapshot.nodes.some((node) => node.stable_key === "div:Message Body"));
});

test("collectDOMSnapshot includes bounded readable page content", async () => {
  const document = new FakeDocument();
  document.title = "A Detailed Research Article";
  const nav = new FakeElement("nav", {}, { innerText: "Home Pricing Sign in" });
  const article = new FakeElement("article");
  const title = new FakeElement("h1", {}, { innerText: "A Detailed Research Article" });
  const intro = new FakeElement("p", {}, {
    innerText: "This article explains how a general page-content extractor should collect readable prose from the current page."
  });
  const detail = new FakeElement("p", {}, {
    innerText: "The extractor should prefer semantic roots, preserve paragraphs, and avoid relying only on interactive controls."
  });
  article.append(title, intro, detail);
  document.body.append(nav, article);

  const adapter = await loadAdapter(document);
  const snapshot = adapter.collectDOMSnapshot();

  assert.equal(snapshot.page_content.title, "A Detailed Research Article");
  assert.match(snapshot.page_content.source, /^article/);
  assert.match(snapshot.page_content.text, /general page-content extractor/);
  assert.match(snapshot.page_content.text, /avoid relying only on interactive controls/);
  assert.equal(snapshot.page_content.truncated, false);
});

test("collectDOMSnapshot extracts readable visual text blocks without paragraph tags", async () => {
  const document = new FakeDocument();
  document.title = "Visual Article";
  const article = new FakeElement("article");
  const section = new FakeElement("section");
  const title = new FakeElement("h1", {}, { innerText: "Visual Article" });
  const first = new FakeElement("span", {}, {
    innerText: "Modern pages sometimes render substantial article prose in styled spans instead of paragraph tags."
  });
  const second = new FakeElement("div", {}, {
    innerText: "The extractor should still preserve these readable text blocks for summarization without a domain-specific rule."
  });
  section.append(title, first, second);
  article.append(section);
  document.body.append(article);

  const adapter = await loadAdapter(document);
  const snapshot = adapter.collectDOMSnapshot();

  assert.match(snapshot.page_content.text, /styled spans instead of paragraph tags/);
  assert.match(snapshot.page_content.text, /without a domain-specific rule/);
  assert.equal(snapshot.page_content.source, "article");
});

test("executeDOMActions updates values, select fields, and checkbox state with DOM events", async () => {
  const { document, nameInput, newsletter, country } = fixtureDocument();
  const adapter = await loadAdapter(document);

  const results = await adapter.executeDOMActions([
    { action: "set_value", stable_key: "input:fullName", text: "Ada Lovelace" },
    { action: "select", stable_key: "select:country", value: "India" },
    { action: "check", stable_key: "input:newsletter" }
  ]);

  assert.deepEqual(results.map((result) => result.succeeded), [true, true, true]);
  assert.equal(nameInput.value, "Ada Lovelace");
  assert.equal(country.value, "in");
  assert.equal(newsletter.checked, true);
  assert.equal(document.activeElement, newsletter);
  assert.ok(nameInput.events.some((event) => event.type === "input"));
  assert.ok(country.events.some((event) => event.type === "change"));
});

test("executeDOMActions activates custom click targets with pointer and mouse events", async () => {
  const document = new FakeDocument();
  let pointerActivated = false;
  const blankDocument = new FakeElement(
    "div",
    { role: "option", "aria-label": "Blank document" },
    {
      innerText: "Blank document",
      onEvent(event) {
        if (event.type === "pointerdown") {
          pointerActivated = true;
        }
      }
    }
  );
  document.body.append(blankDocument);
  const adapter = await loadAdapter(document);

  const results = await adapter.executeDOMActions([
    { action: "click", stable_key: "div:Blank document" }
  ]);

  assert.deepEqual(results.map((result) => result.succeeded), [true]);
  assert.equal(pointerActivated, true);
  assert.equal(blankDocument.clicked, true);
  assert.deepEqual(
    blankDocument.events
      .map((event) => event.type)
      .filter((type) => ["pointerdown", "mousedown", "pointerup", "mouseup"].includes(type)),
    ["pointerdown", "mousedown", "pointerup", "mouseup"]
  );
});

test("executeDOMActions rejects empty select on custom combobox without mutating label text", async () => {
  const document = new FakeDocument();
  const tripType = new FakeElement("div", { role: "combobox", "aria-label": "Round trip" }, {
    innerText: "Round trip"
  });
  delete tripType.value;
  document.body.append(tripType);
  const adapter = await loadAdapter(document);

  const results = await adapter.executeDOMActions([
    { action: "select", stable_key: "div:Round trip", value: "" }
  ]);

  assert.equal(results.length, 1);
  assert.equal(results[0].succeeded, false);
  assert.equal(results[0].message, "Select value is missing");
  assert.equal(tripType.innerText, "Round trip");
  assert.equal(tripType.textContent, "Round trip");
  assert.equal(document.activeElement, null);
});

test("executeDOMActions replaces contenteditable text for set_value", async () => {
  const { document, messageBody } = fixtureDocument();
  const adapter = await loadAdapter(document);

  const results = await adapter.executeDOMActions([
    { action: "set_value", stable_key: "div:Message Body", text: "Fresh draft" },
    { action: "set_value", stable_key: "div:Message Body", text: "Final draft" }
  ]);

  assert.deepEqual(results.map((result) => result.succeeded), [true, true]);
  assert.equal(messageBody.innerText, "Final draft");
  assert.equal(messageBody.textContent, "Final draft");
  assert.ok(messageBody.events.some((event) => event.type === "input"));
});

test("executeDOMActions accepts rich-editor typing when DOM text renders asynchronously", async () => {
  const document = new FakeDocument();
  let pointerActivated = false;
  const editor = new FakeElement(
    "div",
    { "aria-label": "Document content", contenteditable: "true", role: "textbox" },
    {
      innerText: "",
      onEvent(event) {
        if (event.type === "pointerdown") {
          pointerActivated = true;
        }
      }
    }
  );
  delete editor.value;
  document.body.append(editor);
  document.execCommand = (command) => command === "insertText";
  const adapter = await loadAdapter(document);

  const results = await adapter.executeDOMActions([
    { action: "type", stable_key: "div:Document content", text: "Draft text for an editor surface" }
  ]);

  assert.deepEqual(results.map((result) => result.succeeded), [true]);
  assert.equal(pointerActivated, true);
  assert.equal(document.activeElement, editor);
  assert.equal(editor.innerText, "");
  assert.ok(editor.events.some((event) => event.type === "input"));
});

test("executeDOMActions stops after first failed target lookup", async () => {
  const { document, nameInput } = fixtureDocument();
  const adapter = await loadAdapter(document);

  const results = await adapter.executeDOMActions([
    { action: "set_value", stable_key: "missing", text: "Nope" },
    { action: "set_value", stable_key: "input:fullName", text: "Ada" }
  ]);

  assert.equal(results.length, 1);
  assert.equal(results[0].succeeded, false);
  assert.equal(results[0].message, "DOM target not found");
  assert.equal(nameInput.value, "");
});

test("visual actor keyframes keep positive dimensions in tiny viewports", async () => {
  const { document } = fixtureDocument();
  const adapter = await loadAdapter(document);

  globalThis.window.innerWidth = 0;
  globalThis.window.innerHeight = 0;

  const frame = adapter.boundedVisualFrame({
    left: 12,
    top: 18,
    width: 120,
    height: 44,
    radius: 22
  });
  const keyframe = adapter.visualActorKeyframe(frame);

  assert.ok(frame.width > 0);
  assert.ok(frame.height > 0);
  assert.ok(Number.isFinite(frame.left));
  assert.ok(Number.isFinite(frame.top));
  assert.ok(Number.parseFloat(keyframe.width) > 0);
  assert.ok(Number.parseFloat(keyframe.height) > 0);
  assert.doesNotMatch(keyframe.width, /^-/);
  assert.doesNotMatch(keyframe.height, /^-/);
  assert.doesNotMatch(keyframe.width, /NaN/);
  assert.doesNotMatch(keyframe.height, /NaN/);
});

test("executeDOMActions waits for delayed SPA replacement after click", async () => {
  const document = new FakeDocument();
  const newWorkItem = new FakeElement("button", { "aria-label": "New Work Item" }, {
    innerText: "New Work Item",
    onClick() {
      const menu = new FakeElement("div", { role: "menu", "aria-label": "New Work Item" });
      const task = new FakeElement("button", { "aria-label": "Task" }, {
        innerText: "Task",
        onClick(target) {
          setTimeout(() => {
            menu.remove();
          }, 20);
          setTimeout(() => {
            const title = new FakeElement("input", {
              id: "title",
              "aria-label": "Title",
              placeholder: "Enter title"
            });
            document.body.append(title);
          }, 180);
          target.disabled = true;
        }
      });
      menu.append(task);
      document.body.append(menu);
    }
  });
  document.body.append(newWorkItem);
  const adapter = await loadAdapter(document);

  let results = await adapter.executeDOMActions([
    { action: "click", stable_key: "button:New Work Item" }
  ]);
  assert.deepEqual(results.map((result) => result.succeeded), [true]);

  results = await adapter.executeDOMActions([
    { action: "click", stable_key: "button:Task" }
  ]);

  assert.deepEqual(results.map((result) => result.succeeded), [true]);
  const snapshot = adapter.collectDOMSnapshot();
  assert.equal(snapshot.nodes.some((node) => node.stable_key === "button:Task"), false);
  assert.ok(snapshot.nodes.some((node) => node.stable_key === "input:title"));
});
