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

  const { ICONS } = require("./app.js");
  for (const [variant, entry] of Object.entries(ICONS)) {
    for (const rel of [entry.app, entry.bar]) {
      const full = path.join(__dirname, rel);
      assert.ok(fs.existsSync(full), `ICONS.${variant} missing asset: ${rel}`);
      assert.ok(fs.statSync(full).size > 0, `ICONS.${variant} empty asset: ${rel}`);
    }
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

test("3. Site uses real screenshots, ARIA tab roles with roving tabindex, focus-visible styles, and scoped keyboard navigation", () => {
  const js = fs.readFileSync(path.join(__dirname, "app.js"), "utf8");
  const html = fs.readFileSync(path.join(__dirname, "index.html"), "utf8");
  const css = fs.readFileSync(path.join(__dirname, "styles.css"), "utf8");

  assert.ok(!js.includes("document.addEventListener"), "app.js should not register global document key listeners");
  assert.ok(!js.includes("window.addEventListener"), "app.js should not register global window key listeners");
  assert.ok(!js.includes("keyup"), "app.js should not hijack browser keyup shortcuts");
  for (const key of ["ArrowLeft", "ArrowRight", "Home", "End"]) {
    assert.ok(js.includes(key), `app.js should handle ${key} tab navigation`);
  }
  assert.ok(js.includes("tabindex"), "app.js should update roving tabindex on tabs");

  assert.ok(html.includes("assets/screenshots/main-window.png"), "index.html should use real app screenshots");
  assert.ok(html.includes("docs/assets/screenshots/"), "index.html footer should document docs/assets/screenshots/ output path");

  for (const pane of ["main", "menubar", "cheatsheet", "conflicts"]) {
    const tabTag = findTagByAttribute(html, "button", "id", `tab-${pane}`);
    assert.ok(tabTag, `Missing <button> for tab-${pane}`);
    assert.match(tabTag, /\brole="tab"/, `tab-${pane} missing role="tab"`);
    assert.match(tabTag, new RegExp(`\\bdata-tab="${pane}"`), `tab-${pane} missing data-tab="${pane}"`);
    assert.match(tabTag, new RegExp(`\\baria-controls="pane-${pane}"`), `tab-${pane} missing aria-controls="pane-${pane}"`);
    const expectedSelected = pane === "main" ? "true" : "false";
    assert.match(tabTag, new RegExp(`\\baria-selected="${expectedSelected}"`), `tab-${pane} missing aria-selected="${expectedSelected}"`);
    const expectedTabIndex = pane === "main" ? "0" : "-1";
    assert.match(tabTag, new RegExp(`\\btabindex="${expectedTabIndex}"`), `Missing roving tabindex (${expectedTabIndex}) on tab-${pane}`);

    const panelTag = findTagByAttribute(html, "div", "id", `pane-${pane}`);
    assert.ok(panelTag, `Missing preview pane: ${pane}`);
    assert.match(panelTag, new RegExp(`\\bdata-pane="${pane}"`), `pane-${pane} missing data-pane="${pane}"`);
    assert.match(panelTag, /\brole="tabpanel"/, `pane-${pane} missing role="tabpanel"`);
    assert.match(panelTag, new RegExp(`\\baria-labelledby="tab-${pane}"`), `pane-${pane} missing aria-labelledby="tab-${pane}"`);
  }

  assert.ok(css.includes(".view-tab:focus-visible"), "styles.css should define :focus-visible style for .view-tab");
  assert.ok(css.includes(".icon-option-btn:focus-visible"), "styles.css should define :focus-visible style for .icon-option-btn");
  assert.ok(css.includes("prefers-reduced-motion"), "styles.css should respect prefers-reduced-motion");

  const screenshots = [
    "assets/screenshots/main-window.png",
    "assets/screenshots/conflicts-view.png",
    "assets/screenshots/cheatsheet-hud.png",
    "assets/screenshots/menubar-popover.png",
    "assets/screenshots/detail-custom-hotkey.png",
    "assets/screenshots/profile-import-diff.png",
    "assets/screenshots/settings-icons.png",
  ];
  for (const shot of screenshots) {
    assert.ok(html.includes(shot), `index.html should reference ${shot}`);
  }
});

test("3b. nextTabIndex computes roving tab targets and handles bounds", () => {
  const { nextTabIndex } = require("./app.js");
  assert.equal(nextTabIndex(0, "ArrowRight", 4), 1);
  assert.equal(nextTabIndex(3, "ArrowRight", 4), 0);
  assert.equal(nextTabIndex(0, "ArrowLeft", 4), 3);
  assert.equal(nextTabIndex(2, "ArrowLeft", 4), 1);
  assert.equal(nextTabIndex(2, "Home", 4), 0);
  assert.equal(nextTabIndex(1, "End", 4), 3);
  assert.equal(nextTabIndex(1, "Enter", 4), null);
  assert.equal(nextTabIndex(0, "ArrowRight", 0), null);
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
