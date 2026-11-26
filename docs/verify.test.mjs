import test from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import { createRequire } from "node:module";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";
import { createStaticServer, parsePort } from "./serve.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);

const EXPECTED_CSP =
  "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; font-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";

function rawRequest(port, rawPath, method = "GET") {
  return new Promise((resolve, reject) => {
    const req = http.request({ host: "127.0.0.1", port, path: rawPath, method }, (res) => {
      const chunks = [];
      res.on("data", (chunk) => chunks.push(chunk));
      res.on("end", () =>
        resolve({
          status: res.statusCode,
          headers: res.headers,
          body: Buffer.concat(chunks).toString("utf8"),
        })
      );
    });
    req.on("error", reject);
    req.end();
  });
}

function rawGet(port, rawPath) {
  return rawRequest(port, rawPath, "GET");
}

async function rawGetStatus(port, rawPath) {
  const { status } = await rawGet(port, rawPath);
  return status;
}

function assertSecurityHeaders(headers, { svgSandbox = false } = {}) {
  const getHeader = (name) => (typeof headers.get === "function" ? headers.get(name) : headers[name]);
  assert.equal(getHeader("x-content-type-options"), "nosniff");
  assert.equal(getHeader("x-frame-options"), "DENY");
  assert.equal(getHeader("referrer-policy"), "no-referrer");
  assert.equal(
    getHeader("permissions-policy"),
    "camera=(), microphone=(), geolocation=(), payment=(), usb=()"
  );
  const csp = getHeader("content-security-policy");
  assert.ok(csp, "Missing Content-Security-Policy header");
  if (svgSandbox) {
    assert.equal(csp, `${EXPECTED_CSP}; sandbox`);
  } else {
    assert.equal(csp, EXPECTED_CSP);
  }
}

test("1. All static site files, icons, and real app screenshots exist and are non-empty", () => {
  const expectedFiles = [
    "index.html",
    "styles.css",
    "app.js",
    "assets/AppIconA.png",
    "assets/AppIconB.png",
    "assets/AppIconC.png",
    "assets/MenuBarIconA.png",
    "assets/MenuBarIconB.png",
    "assets/MenuBarIconC.png",
    "assets/screenshots/main-window.png",
    "assets/screenshots/conflicts-view.png",
    "assets/screenshots/cheatsheet-hud.png",
    "assets/screenshots/menubar-popover.png",
    "assets/screenshots/detail-custom-hotkey.png",
    "assets/screenshots/profile-import-diff.png",
    "assets/screenshots/settings-icons.png",
  ];

  for (const rel of expectedFiles) {
    const full = path.join(__dirname, rel);
    assert.ok(fs.existsSync(full), `Missing file: ${rel}`);
    assert.ok(fs.statSync(full).size > 0, `Empty file: ${rel}`);
  }

  const { ICONS, SLIDES } = require("./app.js");
  for (const [variant, entry] of Object.entries(ICONS)) {
    for (const rel of [entry.app, entry.bar]) {
      const full = path.join(__dirname, rel);
      assert.ok(fs.existsSync(full), `ICONS.${variant} missing asset: ${rel}`);
      assert.ok(fs.statSync(full).size > 0, `ICONS.${variant} empty asset: ${rel}`);
    }
  }

  assert.equal(SLIDES.length, 5, "SLIDES should cover all 5 lightbox screenshots");
  for (const slide of SLIDES) {
    const full = path.join(__dirname, slide.src);
    assert.ok(fs.existsSync(full), `SLIDES missing asset: ${slide.src}`);
    assert.ok(fs.statSync(full).size > 0, `SLIDES empty asset: ${slide.src}`);
  }
});

test("2. HTML asset references resolve to existing files in docs/", () => {
  const html = fs.readFileSync(path.join(__dirname, "index.html"), "utf8");
  const attrRegex = /(?:src|href)="([^"#?]+)"/g;
  let match;
  while ((match = attrRegex.exec(html)) !== null) {
    const ref = match[1];
    if (/^(?:https?:\/\/|mailto:)/i.test(ref)) continue;
    assert.ok(fs.existsSync(path.join(__dirname, ref)), `Broken reference: ${ref}`);
  }
});

function findTagByAttribute(html, tagName, attrName, attrValue) {
  const tagRegex = new RegExp(`<${tagName}\\b[^>]*>`, "gi");
  const attrRegex = new RegExp(`\\b${attrName}="${attrValue}"`);
  for (const match of html.matchAll(tagRegex)) {
    if (attrRegex.test(match[0])) return match[0];
  }
  return null;
}

test("3. Site uses Indie One-Pager layout, native dialog lightbox, focus-visible styles, and scoped keyboard navigation", () => {
  const js = fs.readFileSync(path.join(__dirname, "app.js"), "utf8");
  const html = fs.readFileSync(path.join(__dirname, "index.html"), "utf8");
  const css = fs.readFileSync(path.join(__dirname, "styles.css"), "utf8");

  assert.ok(!js.includes("document.addEventListener"), "app.js should not register global document key listeners");
  assert.ok(!js.includes("window.addEventListener"), "app.js should not register global window key listeners");
  assert.ok(!js.includes("keyup"), "app.js should not hijack browser keyup shortcuts");
  for (const key of ["ArrowLeft", "ArrowRight", "Home", "End"]) {
    assert.ok(js.includes(key), `app.js should handle ${key} lightbox navigation`);
  }

  assert.ok(html.includes("docs/assets/screenshots/"), "index.html footer should document docs/assets/screenshots/ output path");

  const dialogTag = findTagByAttribute(html, "dialog", "id", "lightbox");
  assert.ok(dialogTag, "Missing <dialog id=\"lightbox\">");
  assert.match(dialogTag, /\baria-labelledby="lb-title"/, "Lightbox dialog missing aria-labelledby=\"lb-title\"");

  assert.ok(findTagByAttribute(html, "button", "id", "theme-toggle"), "Missing #theme-toggle button");
  assert.ok(findTagByAttribute(html, "button", "id", "copy-cmd"), "Missing #copy-cmd button");

  for (let i = 0; i < 5; i += 1) {
    assert.ok(
      findTagByAttribute(html, "button", "data-slide-index", String(i)),
      `Missing thumbnail trigger with data-slide-index="${i}"`
    );
  }

  for (const variant of ["A", "B", "C"]) {
    assert.ok(
      findTagByAttribute(html, "button", "data-icon-variant", variant),
      `Missing icon switcher button for variant ${variant}`
    );
  }

  for (const selector of [
    ".theme-toggle:focus-visible",
    ".thumb-btn:focus-visible",
    ".icon-pill:focus-visible",
    ".lb-btn:focus-visible",
  ]) {
    assert.ok(css.includes(selector), `styles.css should define ${selector}`);
  }
  assert.ok(css.includes("prefers-reduced-motion"), "styles.css should respect prefers-reduced-motion");

  const featuredScreenshots = [
    "assets/screenshots/main-window.png",
    "assets/screenshots/conflicts-view.png",
    "assets/screenshots/cheatsheet-hud.png",
    "assets/screenshots/menubar-popover.png",
    "assets/screenshots/detail-custom-hotkey.png",
    "assets/screenshots/profile-import-diff.png",
  ];
  for (const shot of featuredScreenshots) {
    assert.ok(html.includes(shot), `index.html should reference ${shot}`);
  }
});

test("3b. nextSlideIndex computes wrapping lightbox targets and handles bounds", () => {
  const { nextSlideIndex } = require("./app.js");
  assert.equal(nextSlideIndex(0, "ArrowRight", 5), 1);
  assert.equal(nextSlideIndex(4, "ArrowRight", 5), 0);
  assert.equal(nextSlideIndex(0, "ArrowLeft", 5), 4);
  assert.equal(nextSlideIndex(3, "ArrowLeft", 5), 2);
  assert.equal(nextSlideIndex(3, "Home", 5), 0);
  assert.equal(nextSlideIndex(1, "End", 5), 4);
  assert.equal(nextSlideIndex(1, "Enter", 5), null);
  assert.equal(nextSlideIndex(0, "ArrowRight", 0), null);
});

test("4. Static HTTP server serves assets with 200, X-Content-Type-Options: nosniff, and enforces 400/403/404/405/HEAD", async () => {
  const server = createStaticServer(__dirname);
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const { port } = server.address();

  try {
    const resHtml = await fetch(`http://127.0.0.1:${port}/`);
    assert.equal(resHtml.status, 200);
    assert.equal(resHtml.headers.get("x-content-type-options"), "nosniff");

    const resCss = await fetch(`http://127.0.0.1:${port}/styles.css`);
    assert.equal(resCss.status, 200);
    assert.equal(resCss.headers.get("content-type"), "text/css; charset=utf-8");
    assert.equal(resCss.headers.get("x-content-type-options"), "nosniff");

    const resHead = await fetch(`http://127.0.0.1:${port}/`, { method: "HEAD" });
    assert.equal(resHead.status, 200);
    assert.equal(resHead.headers.get("x-content-type-options"), "nosniff");
    assert.equal(await resHead.text(), "");

    const resPost = await fetch(`http://127.0.0.1:${port}/`, { method: "POST" });
    assert.equal(resPost.status, 405);
    assert.equal(resPost.headers.get("x-content-type-options"), "nosniff");

    const resMissing = await fetch(`http://127.0.0.1:${port}/nonexistent.png`);
    assert.equal(resMissing.status, 404);
    assert.equal(resMissing.headers.get("x-content-type-options"), "nosniff");

    const resMalformed = await rawGet(port, "/%E0%A4%A");
    assert.equal(resMalformed.status, 400);
    assert.equal(resMalformed.headers["x-content-type-options"], "nosniff");

    assert.equal(await rawGetStatus(port, "/../Makefile"), 403);
    assert.equal(await rawGetStatus(port, "/%2e%2e/Makefile"), 403);
    assert.equal(await rawGetStatus(port, "/%2e%2e/docs-private/secret.txt"), 403);

    const resShot = await fetch(`http://127.0.0.1:${port}/assets/screenshots/main-window.png`);
    assert.equal(resShot.status, 200);
    assert.equal(resShot.headers.get("content-type"), "image/png");
    assert.equal(resShot.headers.get("x-content-type-options"), "nosniff");
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
});

test("5. Static HTTP server blocks symlink escapes outside root with 403", async () => {
  const tmpBase = fs.mkdtempSync(path.join(os.tmpdir(), "sm-docs-symlink-"));
  const rootDir = path.join(tmpBase, "root");
  const outsideDir = path.join(tmpBase, "outside");
  fs.mkdirSync(rootDir);
  fs.mkdirSync(outsideDir);
  fs.writeFileSync(path.join(rootDir, "index.html"), "<h1>ok</h1>");
  const secretFile = path.join(outsideDir, "secret.txt");
  fs.writeFileSync(secretFile, "top-secret");
  fs.symlinkSync(secretFile, path.join(rootDir, "leak.txt"));

  const server = createStaticServer(rootDir);
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const { port } = server.address();

  try {
    const okRes = await fetch(`http://127.0.0.1:${port}/index.html`);
    assert.equal(okRes.status, 200);

    const escapeRes = await fetch(`http://127.0.0.1:${port}/leak.txt`);
    assert.equal(escapeRes.status, 403);
    assert.equal(escapeRes.headers.get("x-content-type-options"), "nosniff");
  } finally {
    await new Promise((resolve) => server.close(resolve));
    fs.rmSync(tmpBase, { recursive: true, force: true });
  }
});

test("6. PORT validation rejects invalid ports and CLI fails cleanly on bad PORT", () => {
  assert.equal(parsePort(undefined), 8080);
  assert.equal(parsePort(""), 8080);
  assert.equal(parsePort("1"), 1);
  assert.equal(parsePort("8080"), 8080);
  assert.equal(parsePort("65535"), 65535);
  assert.equal(parsePort("0", { allowZero: true }), 0);

  for (const invalid of ["0", "-1", "65536", "abc", "80.5", "8080px", "   "]) {
    assert.throws(() => parsePort(invalid), RangeError, `Expected RangeError for PORT=${JSON.stringify(invalid)}`);
  }

  const cliBad = spawnSync(process.execPath, [path.join(__dirname, "serve.mjs")], {
    env: { ...process.env, PORT: "not-a-port" },
    encoding: "utf8",
    timeout: 5000,
  });
  assert.notEqual(cliBad.status, 0);
  assert.match(cliBad.stderr, /Invalid PORT/);
});

test("7. Static HTTP server rejects NUL-byte paths with 400", async () => {
  const server = createStaticServer(__dirname);
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const { port } = server.address();

  try {
    const resNull = await rawGet(port, "/index.html%00.png");
    assert.equal(resNull.status, 400);
    assertSecurityHeaders(resNull.headers);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
});

test("8. Static HTTP server enforces security headers, SVG sandbox CSP, dotfiles/backslashes, /// normalization, HEAD empty error bodies, and method/query handling", async () => {
  const tmpBase = fs.mkdtempSync(path.join(os.tmpdir(), "sm-docs-hardening-"));
  const rootDir = path.join(tmpBase, "root");
  const outsideDir = path.join(tmpBase, "outside");
  fs.mkdirSync(path.join(rootDir, "assets"), { recursive: true });
  fs.mkdirSync(outsideDir);

  fs.writeFileSync(path.join(rootDir, "index.html"), "<!DOCTYPE html><h1>Showcase</h1>");
  fs.writeFileSync(path.join(rootDir, "styles.css"), "body { color: #111; }");
  fs.writeFileSync(path.join(rootDir, "assets", "logo.svg"), "<svg xmlns='http://www.w3.org/2000/svg'></svg>");
  fs.writeFileSync(path.join(rootDir, ".env"), "SECRET=1");
  fs.writeFileSync(path.join(rootDir, ".DS_Store"), "ds");
  fs.writeFileSync(path.join(rootDir, "assets", ".hidden"), "hidden");
  fs.writeFileSync(path.join(outsideDir, "secret.txt"), "outside-secret");
  fs.symlinkSync(outsideDir, path.join(rootDir, "sublink"));

  const server = createStaticServer(rootDir);
  assert.equal(server.requestTimeout, 10_000);
  assert.equal(server.headersTimeout, 5_000);
  assert.equal(server.keepAliveTimeout, 5_000);
  assert.equal(server.maxHeaderSize, 8192);

  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const { port } = server.address();

  try {
    // 200 HTML + security headers
    const resRoot = await rawRequest(port, "/", "GET");
    assert.equal(resRoot.status, 200);
    assertSecurityHeaders(resRoot.headers);

    // /// normalization -> index.html & ///styles.css -> styles.css
    const resMultiSlashRoot = await rawRequest(port, "///", "GET");
    assert.equal(resMultiSlashRoot.status, 200);
    assert.equal(resMultiSlashRoot.body, "<!DOCTYPE html><h1>Showcase</h1>");
    assertSecurityHeaders(resMultiSlashRoot.headers);

    const resMultiSlashCss = await rawRequest(port, "///styles.css", "GET");
    assert.equal(resMultiSlashCss.status, 200);
    assert.equal(resMultiSlashCss.body, "body { color: #111; }");
    assertSecurityHeaders(resMultiSlashCss.headers);

    // .svg gets sandbox CSP
    const resSvg = await rawRequest(port, "/assets/logo.svg", "GET");
    assert.equal(resSvg.status, 200);
    assert.equal(resSvg.headers["content-type"], "image/svg+xml");
    assertSecurityHeaders(resSvg.headers, { svgSandbox: true });

    // Dotfiles -> 403
    for (const dotPath of ["/.env", "/.DS_Store", "/assets/.hidden"]) {
      const resDot = await rawRequest(port, dotPath, "GET");
      assert.equal(resDot.status, 403, `Expected 403 for ${dotPath}`);
      assertSecurityHeaders(resDot.headers);
    }

    // Backslashes -> 403
    for (const slashPath of ["/assets\\logo.svg", "/assets%5Clogo.svg", "/\\"]) {
      const resBackslash = await rawRequest(port, slashPath, "GET");
      assert.equal(resBackslash.status, 403, `Expected 403 for ${slashPath}`);
      assertSecurityHeaders(resBackslash.headers);
    }

    // Symlinked subdirectory escape -> 403
    const resSublink = await rawRequest(port, "/sublink/secret.txt", "GET");
    assert.equal(resSublink.status, 403);
    assertSecurityHeaders(resSublink.headers);

    // Query strings & double-encoded traversal
    const resQuery = await rawRequest(port, "/styles.css?v=123", "GET");
    assert.equal(resQuery.status, 200);
    assertSecurityHeaders(resQuery.headers);

    const resDoubleEncoded = await rawRequest(port, "/%252e%252e/Makefile", "GET");
    assert.notEqual(resDoubleEncoded.status, 200);
    assertSecurityHeaders(resDoubleEncoded.headers);

    // Unsupported methods -> 405 with Allow: GET, HEAD and security headers
    for (const method of ["POST", "PUT", "DELETE", "OPTIONS"]) {
      const resMethod = await rawRequest(port, "/", method);
      assert.equal(resMethod.status, 405, `Expected 405 for ${method}`);
      assert.equal(resMethod.headers.allow, "GET, HEAD");
      assertSecurityHeaders(resMethod.headers);
    }

    // HEAD error responses must suppress body
    const resHead404 = await rawRequest(port, "/missing.png", "HEAD");
    assert.equal(resHead404.status, 404);
    assert.equal(resHead404.body, "");
    assertSecurityHeaders(resHead404.headers);

    const resHead403 = await rawRequest(port, "/.env", "HEAD");
    assert.equal(resHead403.status, 403);
    assert.equal(resHead403.body, "");
    assertSecurityHeaders(resHead403.headers);
  } finally {
    await new Promise((resolve) => server.close(resolve));
    fs.rmSync(tmpBase, { recursive: true, force: true });
  }
});

function createMockElement(id, attrs = {}, opts = {}) {
  const listeners = new Map();
  const attributes = new Map(Object.entries(attrs));
  const classes = new Set();
  const el = {
    id,
    value: "",
    src: "",
    alt: "",
    href: "",
    textContent: "",
    style: {},
    focusCalls: 0,
    getAttribute(name) {
      return attributes.has(name) ? attributes.get(name) : null;
    },
    setAttribute(name, val) {
      attributes.set(name, String(val));
    },
    removeAttribute(name) {
      attributes.delete(name);
    },
    hasAttribute(name) {
      return attributes.has(name);
    },
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, []);
      listeners.get(type).push(fn);
    },
    dispatchEvent(event) {
      const evt = {
        target: el,
        defaultPrevented: false,
        preventDefault() {
          this.defaultPrevented = true;
        },
        ...event,
      };
      for (const fn of listeners.get(evt.type) || []) {
        fn(evt);
      }
      return evt;
    },
    click() {
      return el.dispatchEvent({ type: "click", target: el });
    },
    focus() {
      el.focusCalls += 1;
      if (opts.onFocus) opts.onFocus(el);
    },
    select() {},
    remove() {},
    classList: {
      toggle(name, force) {
        if (force === undefined) {
          if (classes.has(name)) classes.delete(name);
          else classes.add(name);
        } else if (force) {
          classes.add(name);
        } else {
          classes.delete(name);
        }
      },
      contains(name) {
        return classes.has(name);
      },
    },
  };
  return el;
}

function runAppInMockDom({ nativeDialog = true, execCommandResult = false } = {}) {
  const elementsById = new Map();
  const activeFocus = { current: null };
  const trackFocus = (el) => {
    activeFocus.current = el;
  };

  const lightbox = createMockElement("lightbox", {}, { onFocus: trackFocus });
  if (nativeDialog) {
    lightbox.open = false;
    lightbox.showModal = () => {
      lightbox.open = true;
      lightbox.setAttribute("open", "");
    };
    lightbox.close = () => {
      lightbox.open = false;
      lightbox.removeAttribute("open");
      lightbox.dispatchEvent({ type: "close" });
    };
  }

  const copyBtn = createMockElement("copy-cmd", { "data-copy": "make run" }, { onFocus: trackFocus });
  const copyFeedback = createMockElement("copy-feedback");
  const themeToggle = createMockElement("theme-toggle", {}, { onFocus: trackFocus });
  const lbImg = createMockElement("lb-img");
  const lbTitle = createMockElement("lb-title");
  const lbCounter = createMockElement("lb-counter");
  const lbPrev = createMockElement("lb-prev", {}, { onFocus: trackFocus });
  const lbNext = createMockElement("lb-next", {}, { onFocus: trackFocus });
  const lbClose = createMockElement("lb-close", {}, { onFocus: trackFocus });

  for (const el of [lightbox, copyBtn, copyFeedback, themeToggle, lbImg, lbTitle, lbCounter, lbPrev, lbNext, lbClose]) {
    elementsById.set(el.id, el);
  }

  const slideTrigger0 = createMockElement("slide-0", { "data-slide-index": "0" }, { onFocus: trackFocus });
  const slideTriggerBad = createMockElement("slide-bad", { "data-slide-index": "not-an-int" }, { onFocus: trackFocus });
  const slideTriggerFloat = createMockElement("slide-float", { "data-slide-index": "1.5" }, { onFocus: trackFocus });

  const documentElement = createMockElement("html", { "data-theme": "light" });
  const mockDocument = {
    documentElement,
    body: {
      appendChild() {},
    },
    getElementById(id) {
      return elementsById.get(id) || null;
    },
    querySelector() {
      return null;
    },
    querySelectorAll(selector) {
      if (selector === "[data-slide-index]") {
        return [slideTrigger0, slideTriggerBad, slideTriggerFloat];
      }
      return [];
    },
    createElement(tag) {
      return createMockElement(tag);
    },
    execCommand() {
      return execCommandResult;
    },
  };

  const jsSource = fs.readFileSync(path.join(__dirname, "app.js"), "utf8");
  const context = {
    document: mockDocument,
    navigator: {},
    setTimeout: () => 1,
    clearTimeout: () => {},
  };
  vm.runInNewContext(jsSource, context);

  return {
    lightbox,
    lbClose,
    lbCounter,
    lbTitle,
    slideTrigger0,
    slideTriggerBad,
    slideTriggerFloat,
    copyBtn,
    copyFeedback,
    activeFocus,
  };
}

test("9. app.js restores focus on both native <dialog>.close() and fallback close, validates integer slide indices, and hardens clipboard fallback", async () => {
  // Native <dialog> mode
  const nativeEnv = runAppInMockDom({ nativeDialog: true });
  nativeEnv.slideTriggerBad.click();
  assert.equal(nativeEnv.lightbox.hasAttribute("open"), false, "Non-integer data-slide-index should not open lightbox");
  nativeEnv.slideTriggerFloat.click();
  assert.equal(nativeEnv.lightbox.hasAttribute("open"), false, "Float data-slide-index should not open lightbox");

  nativeEnv.slideTrigger0.click();
  assert.equal(nativeEnv.lightbox.hasAttribute("open"), true);
  assert.equal(nativeEnv.activeFocus.current, nativeEnv.lbClose);
  assert.equal(nativeEnv.lbCounter.textContent, "1 / 5");

  nativeEnv.lbClose.click();
  assert.equal(nativeEnv.lightbox.hasAttribute("open"), false);
  assert.equal(nativeEnv.activeFocus.current, nativeEnv.slideTrigger0, "Native close should restore focus to trigger");

  // Fallback mode (no showModal / close)
  const fallbackEnv = runAppInMockDom({ nativeDialog: false, execCommandResult: false });
  fallbackEnv.slideTrigger0.click();
  assert.equal(fallbackEnv.lightbox.hasAttribute("open"), true);
  assert.equal(fallbackEnv.activeFocus.current, fallbackEnv.lbClose);

  // Close via fallback close button
  fallbackEnv.lbClose.click();
  assert.equal(fallbackEnv.lightbox.hasAttribute("open"), false);
  assert.equal(fallbackEnv.activeFocus.current, fallbackEnv.slideTrigger0, "Fallback close button should restore focus");

  // Re-open and close via fallback backdrop click
  fallbackEnv.slideTrigger0.click();
  assert.equal(fallbackEnv.lightbox.hasAttribute("open"), true);
  fallbackEnv.lightbox.dispatchEvent({ type: "click", target: fallbackEnv.lightbox });
  assert.equal(fallbackEnv.lightbox.hasAttribute("open"), false);
  assert.equal(fallbackEnv.activeFocus.current, fallbackEnv.slideTrigger0, "Fallback backdrop click should restore focus");

  // Re-open and close via fallback Escape keydown
  fallbackEnv.slideTrigger0.click();
  assert.equal(fallbackEnv.lightbox.hasAttribute("open"), true);
  const escEvent = fallbackEnv.lightbox.dispatchEvent({ type: "keydown", key: "Escape" });
  assert.equal(escEvent.defaultPrevented, true);
  assert.equal(fallbackEnv.lightbox.hasAttribute("open"), false);
  assert.equal(fallbackEnv.activeFocus.current, fallbackEnv.slideTrigger0, "Fallback Escape should restore focus");

  // Clipboard fallback failure should not display "Copied!" and should restore focus to #copy-cmd
  await fallbackEnv.copyBtn.click();
  assert.notEqual(fallbackEnv.copyFeedback.textContent, "Copied!");
  assert.equal(fallbackEnv.activeFocus.current, fallbackEnv.copyBtn);
});

function hexToContrastWithWhite(hex) {
  const clean = hex.replace("#", "");
  const r = parseInt(clean.slice(0, 2), 16) / 255;
  const g = parseInt(clean.slice(2, 4), 16) / 255;
  const b = parseInt(clean.slice(4, 6), 16) / 255;
  const toLinear = (c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
  const lum = 0.2126 * toLinear(r) + 0.7152 * toLinear(g) + 0.0722 * toLinear(b);
  return 1.05 / (lum + 0.05);
}

test("10. Accessibility & CSS hardening: aria-live regions, overflow-x: clip, fallback dialog overlay, and dark-mode .btn-primary WCAG AA contrast", () => {
  const html = fs.readFileSync(path.join(__dirname, "index.html"), "utf8");
  const css = fs.readFileSync(path.join(__dirname, "styles.css"), "utf8");

  const copyFeedbackTag = findTagByAttribute(html, "span", "id", "copy-feedback");
  assert.ok(copyFeedbackTag, "Missing #copy-feedback");
  assert.match(copyFeedbackTag, /\baria-live="polite"/, "#copy-feedback should have aria-live=\"polite\"");

  const lbCounterTag = findTagByAttribute(html, "span", "id", "lb-counter");
  assert.ok(lbCounterTag, "Missing #lb-counter");
  assert.match(lbCounterTag, /\baria-live="polite"/, "#lb-counter should have aria-live=\"polite\"");

  assert.match(css, /overflow-x:\s*clip;/, "styles.css should use overflow-x: clip");
  assert.match(
    css,
    /dialog\.lightbox\[open\]\s*\{[^}]*position:\s*fixed;[^}]*inset:\s*0;/s,
    "dialog.lightbox[open] should style centered fixed overlay for fallback"
  );

  const darkBtnMatch = css.match(/html\[data-theme="dark"\]\s+\.btn-primary\s*\{[^}]*background:\s*(#[0-9a-fA-F]{6});/);
  assert.ok(darkBtnMatch, "Missing dark-mode .btn-primary background override");
  const contrast = hexToContrastWithWhite(darkBtnMatch[1]);
  assert.ok(contrast >= 4.5, `Dark-mode .btn-primary (${darkBtnMatch[1]}) contrast ${contrast.toFixed(2)} < 4.5`);

  const darkBtnHoverMatch = css.match(
    /html\[data-theme="dark"\]\s+\.btn-primary:hover\s*\{[^}]*background:\s*(#[0-9a-fA-F]{6});/
  );
  assert.ok(darkBtnHoverMatch, "Missing dark-mode .btn-primary:hover background override");
  const hoverContrast = hexToContrastWithWhite(darkBtnHoverMatch[1]);
  assert.ok(
    hoverContrast >= 4.5,
    `Dark-mode .btn-primary:hover (${darkBtnHoverMatch[1]}) contrast ${hoverContrast.toFixed(2)} < 4.5`
  );
});
