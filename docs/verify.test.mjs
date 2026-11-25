import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import http from "node:http";
import { createRequire } from "node:module";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { createStaticServer } from "./serve.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);

function rawGetStatus(port, rawPath) {
  return new Promise((resolve, reject) => {
    const req = http.request({ host: "127.0.0.1", port, path: rawPath, method: "GET" }, (res) => {
      res.resume();
      res.on("end", () => resolve(res.statusCode));
    });
    req.on("error", reject);
    req.end();
  });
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
    assert.ok(fs.existsSync(path.join(__dirname, ref)), `Broken reference: ${ref}`);
  }
});

test("3. Site uses real screenshots, ARIA tab roles, and does not hijack keyboard events", () => {
  const js = fs.readFileSync(path.join(__dirname, "app.js"), "utf8");
  const html = fs.readFileSync(path.join(__dirname, "index.html"), "utf8");

  assert.ok(!js.includes("keydown"), "app.js should not hijack browser keydown shortcuts");
  assert.ok(!js.includes("keyup"), "app.js should not hijack browser keyup shortcuts");
  assert.ok(html.includes("assets/screenshots/main-window.png"), "index.html should use real app screenshots");

  for (const pane of ["main", "menubar", "cheatsheet", "conflicts"]) {
    assert.ok(html.includes(`data-pane="${pane}"`), `Missing preview pane: ${pane}`);
    assert.ok(html.includes(`role="tabpanel" aria-labelledby="tab-${pane}"`), `Missing tabpanel ARIA attributes: ${pane}`);
  }
});

test("4. Static HTTP server serves assets with 200 and enforces 403/404/405/HEAD", async () => {
  const server = createStaticServer(__dirname);
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const { port } = server.address();

  try {
    const resHtml = await fetch(`http://127.0.0.1:${port}/`);
    assert.equal(resHtml.status, 200);

    const resCss = await fetch(`http://127.0.0.1:${port}/styles.css`);
    assert.equal(resCss.status, 200);
    assert.equal(resCss.headers.get("content-type"), "text/css; charset=utf-8");

    const resHead = await fetch(`http://127.0.0.1:${port}/`, { method: "HEAD" });
    assert.equal(resHead.status, 200);
    assert.equal(await resHead.text(), "");

    const resPost = await fetch(`http://127.0.0.1:${port}/`, { method: "POST" });
    assert.equal(resPost.status, 405);

    const resMissing = await fetch(`http://127.0.0.1:${port}/nonexistent.png`);
    assert.equal(resMissing.status, 404);

    assert.equal(await rawGetStatus(port, "/../Makefile"), 403);
    assert.equal(await rawGetStatus(port, "/%2e%2e/Makefile"), 403);
    assert.equal(await rawGetStatus(port, "/%2e%2e/docs-private/secret.txt"), 403);

    const resShot = await fetch(`http://127.0.0.1:${port}/assets/screenshots/main-window.png`);
    assert.equal(resShot.status, 200);
    assert.equal(resShot.headers.get("content-type"), "image/png");
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
});
