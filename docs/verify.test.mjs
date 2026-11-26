import test from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import { createRequire } from "node:module";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createStaticServer, parsePort } from "./serve.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);

function rawGet(port, rawPath) {
  return new Promise((resolve, reject) => {
    const req = http.request({ host: "127.0.0.1", port, path: rawPath, method: "GET" }, (res) => {
      res.resume();
      res.on("end", () => resolve({ status: res.statusCode, headers: res.headers }));
    });
    req.on("error", reject);
    req.end();
  });
}

async function rawGetStatus(port, rawPath) {
  const { status } = await rawGet(port, rawPath);
  return status;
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
    assert.equal(resNull.headers["x-content-type-options"], "nosniff");
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
});
