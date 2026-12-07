import fs from "node:fs";
import http from "node:http";
import path from "node:path";
import { buildRuntimeConfigJs, isJwtExpired, proxyBackendRequest, proxyBackendUpgrade } from "./backend_proxy.mjs";
import { isLoopbackHost, readVaultAdminToken, readVaultCredentialSecret } from "./crypto_vault.mjs";
import { ensureDeviceRegisteredForProxy } from "./device_registrar.mjs";
import { loadOrCreateDeviceIdentity } from "./hardware_bridge.mjs";
import { buildDynamicEntryHtml } from "./dynamic_entry.mjs";

const MIME_MAP = {
  ".js": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".webp": "image/webp",
  ".ico": "image/x-icon",
};

const ENTRY_PATHS = new Set(["/", "/admin"]);

function parseHostHeader(hostHeader) {
  if (!hostHeader) return { hostname: "", port: "" };
  const raw = String(hostHeader).trim().toLowerCase();
  if (raw.startsWith("[")) {
    const end = raw.indexOf("]");
    if (end < 0) return { hostname: "", port: "" };
    const rest = raw.slice(end + 1);
    return { hostname: raw.slice(1, end), port: rest.startsWith(":") ? rest.slice(1) : "" };
  }
  const idx = raw.lastIndexOf(":");
  if (idx >= 0 && raw.indexOf(":") === idx) {
    return { hostname: raw.slice(0, idx), port: raw.slice(idx + 1) };
  }
  return { hostname: raw, port: "" };
}

function isTrustedLoopbackOrigin(originHeader, boundPort) {
  try {
    const parsed = new URL(String(originHeader));
    if (parsed.protocol !== "http:" || !isLoopbackHost(parsed.hostname)) return false;
    const originPort = parsed.port || "80";
    return !boundPort || originPort === String(boundPort);
  } catch {
    return false;
  }
}

function isTrustedLoopbackRequest(req, allowNonLoopback, boundPort = 0) {
  if (allowNonLoopback) return true;
  if (req.headers["access-control-request-private-network"]) return false;
  const { hostname, port } = parseHostHeader(req.headers.host);
  if (!hostname || !isLoopbackHost(hostname)) return false;
  if (boundPort && port && port !== String(boundPort)) return false;
  if (req.headers.origin && !isTrustedLoopbackOrigin(req.headers.origin, boundPort)) return false;
  return true;
}

function isBlockedByFetchMetadata(req, pathname, isUpgrade = false) {
  const fetchSite = String(req.headers["sec-fetch-site"] || "").toLowerCase();
  const fetchMode = String(req.headers["sec-fetch-mode"] || "").toLowerCase();
  if (!fetchSite || fetchSite === "same-origin" || fetchSite === "none") return false;
  if (isUpgrade) return true;
  if (fetchSite === "cross-site") {
    return !(fetchMode === "navigate" && req.method === "GET" && ENTRY_PATHS.has(pathname));
  }
  if (fetchSite === "same-site") {
    const isSensitive = pathname.startsWith("/api/") || pathname.startsWith("/ws/") || pathname === "/runtime-config.js";
    return isSensitive || (req.method !== "GET" && req.method !== "HEAD");
  }
  return false;
}

function resolveSafeStaticFile(realWebDir, pathname) {
  if (pathname.includes("\0") || pathname.includes("..")) return "";
  const rel = pathname === "/favicon.ico" ? "assets/Logo_Gambar_crop.png" : pathname.replace(/^[/\\]+/, "");
  const candidate = path.resolve(realWebDir, rel);
  if (!candidate.startsWith(realWebDir + path.sep) || !fs.existsSync(candidate)) return "";
  try {
    const realTarget = fs.realpathSync(candidate);
    if (!realTarget.startsWith(realWebDir + path.sep) || fs.statSync(realTarget).isDirectory()) return "";
    return realTarget;
  } catch {
    return "";
  }
}

const PERMISSIONS_POLICY =
  "geolocation=(self), camera=(self), microphone=(self), payment=(), usb=(), bluetooth=(), serial=(), hid=()";

function buildLoopbackCsp(backendOrigin) {
  return [
    "default-src 'self'",
    "script-src 'self'",
    "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com",
    "font-src 'self' https://fonts.gstatic.com data:",
    "img-src 'self' data: blob: https://*.tile.openstreetmap.org https://tile.openstreetmap.org https://*.basemaps.cartocdn.com",
    "media-src 'self' data: blob: mediastream:",
    `connect-src 'self' ws://127.0.0.1:* ws://localhost:* wss://127.0.0.1:* wss://localhost:* https://*.livekit.cloud wss://*.livekit.cloud ${backendOrigin}`,
    "object-src 'none'",
    "frame-ancestors 'none'",
    "form-action 'self'",
    "base-uri 'self'",
  ].join("; ");
}

function applyLoopbackSecurityHeaders(res, csp) {
  res.setHeader("X-Content-Type-Options", "nosniff");
  res.setHeader("X-Frame-Options", "DENY");
  res.setHeader("Referrer-Policy", "strict-origin-when-cross-origin");
  res.setHeader("Cross-Origin-Resource-Policy", "same-origin");
  res.setHeader("Cross-Origin-Opener-Policy", "same-origin");
  res.setHeader("Permissions-Policy", PERMISSIONS_POLICY);
  res.setHeader("Content-Security-Policy", csp);
  res.setHeader("Cache-Control", "no-cache, no-store, must-revalidate");
}

function isBackendProxyPath(pathname) {
  return pathname.startsWith("/api/") || pathname === "/health" || pathname.startsWith("/health/") || pathname === "/ready";
}

async function handleLoopbackHttpRequest(req, res, ctx) {
  const boundPort = ctx.server.address()?.port || Number(ctx.port) || 0;
  if (!isTrustedLoopbackRequest(req, ctx.allowNonLoopback, boundPort)) {
    res.statusCode = 403;
    res.end("Forbidden: untrusted Host, Origin, or Private Network Access header.");
    return;
  }
  res.setHeader("Vary", "Origin, Sec-Fetch-Dest, Sec-Fetch-Mode, Sec-Fetch-Site");
  const reqUrl = new URL(req.url || "/", `http://${ctx.host}:${boundPort || ctx.port}`);
  const pathname = reqUrl.pathname;
  if (isBlockedByFetchMetadata(req, pathname, false)) {
    res.statusCode = 403;
    res.end("Forbidden: cross-site or cross-port loopback request blocked.");
    return;
  }
  applyLoopbackSecurityHeaders(res, ctx.csp);
  if (isBackendProxyPath(pathname)) {
    await proxyBackendRequest(req, res, ctx.backendUrl, reqUrl, ctx.getToken(), ctx.deviceIdentity, ctx.clearToken);
    return;
  }
  if (pathname === "/runtime-config.js") {
    res.setHeader("Content-Type", MIME_MAP[".js"]);
    res.statusCode = 200;
    res.end(Buffer.from(buildRuntimeConfigJs(ctx.backendUrl, ctx.deviceIdentity.deviceId), "utf8"));
    return;
  }
  if (ENTRY_PATHS.has(pathname)) {
    res.setHeader("Content-Type", "text/html; charset=utf-8");
    res.setHeader("X-Commensys-Entry", "dynamic-streaming");
    res.statusCode = 200;
    res.end(Buffer.from(buildDynamicEntryHtml(), "utf8"));
    return;
  }
  const targetFile = resolveSafeStaticFile(ctx.realWebDir, pathname);
  if (!targetFile) {
    res.statusCode = 404;
    res.end("Not found");
    return;
  }
  res.setHeader("Content-Type", MIME_MAP[path.extname(targetFile).toLowerCase()] || "application/octet-stream");
  res.statusCode = 200;
  res.end(fs.readFileSync(targetFile));
}

export function startLoopbackAdminServer({
  host = "127.0.0.1",
  port = 1880,
  backendUrl = "http://127.0.0.1:8000",
  allowNonLoopback = false,
  webDir,
  dataDir = "",
  cliBearerToken = "",
}) {
  if (!allowNonLoopback && !isLoopbackHost(host)) {
    throw new Error(`Refusing non-loopback host '${host}'. Admin Web binds strictly to 127.0.0.1.`);
  }
  const realWebDir = fs.existsSync(webDir) ? fs.realpathSync(path.resolve(webDir)) : path.resolve(webDir);
  let activeVaultToken = String(cliBearerToken || readVaultAdminToken(dataDir) || "");
  if (activeVaultToken && isJwtExpired(activeVaultToken)) activeVaultToken = "";
  const deviceIdentity = loadOrCreateDeviceIdentity(dataDir, readVaultCredentialSecret(dataDir));
  if (activeVaultToken) {
    ensureDeviceRegisteredForProxy(backendUrl, `Bearer ${activeVaultToken}`, deviceIdentity, "/api/init").catch((err) => {
      console.warn?.(`[loopback-server] Startup registration skipped: ${err?.message || err}`);
    });
  }
  const ctx = {
    host, port, backendUrl, allowNonLoopback, realWebDir, deviceIdentity,
    csp: buildLoopbackCsp(new URL(backendUrl).origin),
    getToken: () => activeVaultToken,
    clearToken: () => { activeVaultToken = ""; },
    server: null,
  };
  const server = http.createServer((req, res) => handleLoopbackHttpRequest(req, res, ctx));
  ctx.server = server;

  server.on("upgrade", (req, socket, head) => {
    const boundPort = server.address()?.port || Number(port) || 0;
    const rawUrl = String(req.url || "/");
    if (!isTrustedLoopbackRequest(req, allowNonLoopback, boundPort) || isBlockedByFetchMetadata(req, rawUrl, true)) {
      socket.write("HTTP/1.1 403 Forbidden\r\nConnection: close\r\n\r\n");
      socket.destroy();
      return;
    }
    proxyBackendUpgrade(req, socket, head, backendUrl, activeVaultToken);
  });

  return new Promise((resolve, reject) => {
    server.on("error", reject);
    server.listen(Number(port), host, () => resolve(server));
  });
}
