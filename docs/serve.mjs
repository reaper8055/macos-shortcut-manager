import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

const MIME_TYPES = {
  ".html": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".mjs": "application/javascript; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".png": "image/png",
  ".svg": "image/svg+xml",
  ".ico": "image/x-icon",
};

const DEFAULT_CSP =
  "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; font-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";

const SHARED_SECURITY_HEADERS = {
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "DENY",
  "Referrer-Policy": "no-referrer",
  "Permissions-Policy": "camera=(), microphone=(), geolocation=(), payment=(), usb=()",
};

export function parsePort(value, { allowZero = false } = {}) {
  if (value === undefined || value === "") {
    return 8080;
  }

  const trimmed = String(value).trim();
  if (!/^\d+$/.test(trimmed)) {
    throw new RangeError(`Invalid PORT "${value}": expected an integer in ${allowZero ? "0" : "1"}...65535`);
  }

  const port = Number(trimmed);
  const minPort = allowZero ? 0 : 1;
  if (!Number.isSafeInteger(port) || port < minPort || port > 65535) {
    throw new RangeError(`Invalid PORT "${value}": expected an integer in ${minPort}...65535`);
  }

  return port;
}

function sendText(res, statusCode, body, extraHeaders = {}, method = "GET") {
  res.writeHead(statusCode, {
    ...SHARED_SECURITY_HEADERS,
    "Content-Security-Policy": DEFAULT_CSP,
    "Content-Type": "text/plain; charset=utf-8",
    "Content-Length": String(Buffer.byteLength(body)),
    ...extraHeaders,
  });
  res.end(method === "HEAD" ? undefined : body);
}

export function createStaticServer(rootDir = __dirname) {
  const resolvedRoot = path.resolve(rootDir);
  const realRoot = fs.realpathSync(resolvedRoot);

  const server = http.createServer({ maxHeaderSize: 8192 }, (req, res) => {
    if (req.method !== "GET" && req.method !== "HEAD") {
      sendText(res, 405, "Method Not Allowed", { Allow: "GET, HEAD" }, req.method);
      return;
    }

    let decodedPath;
    try {
      decodedPath = decodeURIComponent((req.url || "/").split("?")[0]);
    } catch {
      sendText(res, 400, "Bad Request", {}, req.method);
      return;
    }

    if (decodedPath.includes("\0")) {
      sendText(res, 400, "Bad Request", {}, req.method);
      return;
    }

    if (decodedPath.includes("\\")) {
      sendText(res, 403, "Forbidden", {}, req.method);
      return;
    }

    const trimmedPath = decodedPath.replace(/^\/+/, "");
    const relPath = trimmedPath === "" ? "index.html" : trimmedPath;
    const segments = relPath.split("/").filter((segment) => segment.length > 0);
    if (segments.some((segment) => segment.startsWith("."))) {
      sendText(res, 403, "Forbidden", {}, req.method);
      return;
    }

    const safePath = path.resolve(resolvedRoot, relPath);

    if (safePath !== resolvedRoot && !safePath.startsWith(resolvedRoot + path.sep)) {
      sendText(res, 403, "Forbidden", {}, req.method);
      return;
    }

    fs.realpath(safePath, (realErr, realPath) => {
      if (realErr) {
        sendText(res, 404, "Not Found", {}, req.method);
        return;
      }

      if (realPath !== realRoot && !realPath.startsWith(realRoot + path.sep)) {
        sendText(res, 403, "Forbidden", {}, req.method);
        return;
      }

      fs.stat(realPath, (statErr, stats) => {
        if (statErr || !stats.isFile()) {
          sendText(res, 404, "Not Found", {}, req.method);
          return;
        }

        const ext = path.extname(realPath).toLowerCase();
        const csp = ext === ".svg" ? `${DEFAULT_CSP}; sandbox` : DEFAULT_CSP;
        const headers = {
          ...SHARED_SECURITY_HEADERS,
          "Content-Security-Policy": csp,
          "Content-Type": MIME_TYPES[ext] || "application/octet-stream",
          "Content-Length": String(stats.size),
          "Cache-Control": "no-cache",
        };

        if (req.method === "HEAD") {
          res.writeHead(200, headers);
          res.end();
          return;
        }

        fs.readFile(realPath, (readErr, data) => {
          if (readErr) {
            sendText(res, 404, "Not Found", {}, req.method);
            return;
          }
          res.writeHead(200, headers);
          res.end(data);
        });
      });
    });
  });

  server.requestTimeout = 10_000;
  server.headersTimeout = 5_000;
  server.keepAliveTimeout = 5_000;
  server.maxHeaderSize = 8192;

  return server;
}

if (process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url))) {
  let port;
  try {
    port = parsePort(process.env.PORT, { allowZero: true });
  } catch (err) {
    console.error(err.message);
    process.exitCode = 1;
  }

  if (port !== undefined) {
    const server = createStaticServer(__dirname);
    server.listen(port, "127.0.0.1", () => {
      const address = server.address();
      const boundPort = typeof address === "object" && address ? address.port : port;
      console.log(`Shortcut Manager showcase running at http://localhost:${boundPort}`);
    });
  }
}
