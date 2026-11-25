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

function sendText(res, statusCode, body, extraHeaders = {}) {
  res.writeHead(statusCode, {
    "Content-Type": "text/plain; charset=utf-8",
    "X-Content-Type-Options": "nosniff",
    ...extraHeaders,
  });
  res.end(body);
}

export function createStaticServer(rootDir = __dirname) {
  const resolvedRoot = path.resolve(rootDir);
  const realRoot = fs.realpathSync(resolvedRoot);

  return http.createServer((req, res) => {
    if (req.method !== "GET" && req.method !== "HEAD") {
      sendText(res, 405, "Method Not Allowed", { Allow: "GET, HEAD" });
      return;
    }

    let decodedPath;
    try {
      decodedPath = decodeURIComponent((req.url || "/").split("?")[0]);
    } catch {
      sendText(res, 400, "Bad Request");
      return;
    }

    if (decodedPath.includes("\0")) {
      sendText(res, 400, "Bad Request");
      return;
    }

    const relPath = decodedPath === "/" ? "index.html" : decodedPath.replace(/^\/+/, "");
    const safePath = path.resolve(resolvedRoot, relPath);

    if (safePath !== resolvedRoot && !safePath.startsWith(resolvedRoot + path.sep)) {
      sendText(res, 403, "Forbidden");
      return;
    }

    fs.realpath(safePath, (realErr, realPath) => {
      if (realErr) {
        sendText(res, 404, "Not Found");
        return;
      }

      if (realPath !== realRoot && !realPath.startsWith(realRoot + path.sep)) {
        sendText(res, 403, "Forbidden");
        return;
      }

      fs.stat(realPath, (statErr, stats) => {
        if (statErr || !stats.isFile()) {
          sendText(res, 404, "Not Found");
          return;
        }

        const ext = path.extname(realPath).toLowerCase();
        const headers = {
          "Content-Type": MIME_TYPES[ext] || "application/octet-stream",
          "Content-Length": String(stats.size),
          "Cache-Control": "no-cache",
          "X-Content-Type-Options": "nosniff",
        };

        if (req.method === "HEAD") {
          res.writeHead(200, headers);
          res.end();
          return;
        }

        fs.readFile(realPath, (readErr, data) => {
          if (readErr) {
            sendText(res, 404, "Not Found");
            return;
          }
          res.writeHead(200, headers);
          res.end(data);
        });
      });
    });
  });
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
