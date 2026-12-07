import net from "node:net";
import tls from "node:tls";
import { URL } from "node:url";
import { isLoopbackHost } from "./crypto_vault.mjs";
import { ensureDeviceRegisteredForProxy } from "./device_registrar.mjs";

export function enforceBackendTransport(backendUrl, allowInsecureHttp = false) {
  let parsed;
  try {
    parsed = new URL(backendUrl);
  } catch {
    throw new Error(`Invalid backend URL '${backendUrl}'. Provide full http:// or https:// URL.`);
  }
  if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
    throw new Error(`Unsupported backend protocol '${parsed.protocol}'. Use https://.`);
  }
  if (parsed.protocol === "http:" && !isLoopbackHost(parsed.hostname) && !allowInsecureHttp) {
    throw new Error(`Security policy: remote backend '${parsed.hostname}' requires https:// (pass --allow-insecure-http only on trusted private LAN).`);
  }
  return parsed.toString().replace(/\/$/, "");
}

const FORWARD_REQ_HEADERS = [
  "authorization", "content-type", "cookie", "origin", "range", "if-none-match",
  "access-control-request-method", "access-control-request-headers",
  "x-csrf-token", "x-jit-token", "x-client-fingerprint", "idempotency-key", "x-commensys-web-session",
];

function adaptCookieForLocalLoopback(cookieStr) {
  const adapted = String(cookieStr)
    .replace(/;\s*domain=[^;]+/gi, "")
    .replace(/;\s*secure/gi, "");
  return /;\s*samesite=/i.test(adapted) ? adapted : `${adapted}; SameSite=Strict`;
}

const PROXY_TIMEOUT_MS = 30_000;
const UNSAFE_TUNNEL_SEQ_RE = /[\r\n\0]|%0[da]|%00|%2e%2e|%5c/i;
const FORWARD_RES_HEADERS = [
  "content-type", "content-disposition", "accept-ranges", "content-range", "etag", "cache-control",
  "retry-after", "ratelimit-limit", "ratelimit-remaining", "x-audit-archive-batches", "x-audit-archived-new",
  "access-control-allow-origin", "access-control-allow-methods", "access-control-allow-headers",
  "access-control-allow-credentials", "access-control-max-age", "vary",
];
const DEVICE_SIG_HEADERS = ["x-admin-device-id", "x-admin-device-ts", "x-admin-device-nonce", "x-admin-device-sig"];

function isSafeTunnelPath(rawUrl) {
  const s = String(rawUrl || "/");
  return !UNSAFE_TUNNEL_SEQ_RE.test(s) && !s.includes("..") && !s.includes("\\");
}

function sanitizeHeaderValue(raw) {
  const val = Array.isArray(raw) ? raw.join(", ") : String(raw || "");
  if (!val || /[\r\n\0]/.test(val)) return "";
  return val;
}

export function buildRuntimeConfigJs(backendUrl, adminDeviceId = "") {
  const normalizedBackend = String(backendUrl || "http://127.0.0.1:8000").replace(/\/$/, "");
  return [
    "// Dynamic loopback runtime configuration injected by @commensys/admin-cli",
    "window.COMMENCYS_API_BASE = window.location.origin;",
    "window.COMMENCYS_WS_BASE = `${window.location.protocol === 'https:' ? 'wss://' : 'ws://'}${window.location.host}`;",
    `window.COMMENCYS_BACKEND_URL = ${JSON.stringify(normalizedBackend)};`,
    `window.COMMENCYS_ADMIN_DEVICE_ID = ${JSON.stringify(String(adminDeviceId || ""))};`,
    "",
  ].join("\n");
}

const MAX_PROXY_BODY_BYTES = 10 * 1024 * 1024;

export function isJwtExpired(token, skewMs = 5000) {
  const parts = String(token || "").trim().split(".");
  if (parts.length !== 3) return false;
  try {
    const pad = "=".repeat((4 - (parts[1].length % 4)) % 4);
    const payload = JSON.parse(Buffer.from(parts[1].replace(/-/g, "+").replace(/_/g, "/") + pad, "base64").toString("utf8"));
    return typeof payload?.exp === "number" && Number.isFinite(payload.exp) && payload.exp * 1000 <= Date.now() + skewMs;
  } catch {
    return false;
  }
}

async function readRequestBodyLimited(req) {
  const chunks = [];
  let totalBytes = 0;
  for await (const chunk of req) {
    totalBytes += chunk.length;
    if (totalBytes > MAX_PROXY_BODY_BYTES) return { tooLarge: true, body: undefined };
    chunks.push(chunk);
  }
  return { tooLarge: false, body: chunks.length > 0 ? Buffer.concat(chunks) : undefined };
}

async function buildProxyRequestHeaders(req, backendUrl, reqUrl, cliBearerToken, deviceIdentity, onStaleToken) {
  const headers = { "x-forwarded-for": req.socket.remoteAddress || "127.0.0.1" };
  for (const h of FORWARD_REQ_HEADERS) {
    const cleanVal = sanitizeHeaderValue(req.headers[h]);
    if (cleanVal) headers[h] = cleanVal;
  }
  const usableVaultToken = cliBearerToken && !isJwtExpired(cliBearerToken) ? cliBearerToken : "";
  if (cliBearerToken && !usableVaultToken) onStaleToken?.();
  const usedInjectedToken = !headers.authorization && Boolean(usableVaultToken);
  if (usedInjectedToken) headers.authorization = `Bearer ${usableVaultToken}`;
  const pathQuery = `${reqUrl.pathname}${reqUrl.search}`;
  if (deviceIdentity && headers.authorization) {
    const okReg = await ensureDeviceRegisteredForProxy(backendUrl, headers.authorization, deviceIdentity, reqUrl.pathname);
    if (okReg) Object.assign(headers, deviceIdentity.signRequest(req.method || "GET", pathQuery));
  }
  return { headers, usedInjectedToken, pathQuery };
}

function copyUpstreamResponseHeaders(req, res, upstream, buf) {
  for (const h of FORWARD_RES_HEADERS) {
    const val = upstream.headers.get(h);
    if (val) res.setHeader(h, val);
  }
  if (req.method !== "HEAD" && upstream.status !== 204 && upstream.status !== 304) {
    res.setHeader("Content-Length", String(buf.length));
  }
  const cookies = typeof upstream.headers.getSetCookie === "function" ? upstream.headers.getSetCookie() : [];
  if (cookies.length > 0) res.setHeader("Set-Cookie", cookies.map(adaptCookieForLocalLoopback));
}

export async function proxyBackendRequest(req, res, backendUrl, reqUrl, cliBearerToken = "", deviceIdentity = null, onStaleToken = null) {
  if (!isSafeTunnelPath(req.url)) {
    res.statusCode = 400;
    res.setHeader("Content-Type", "application/json");
    res.end(JSON.stringify({ detail: "Rejected unsafe proxy path sequence." }));
    return;
  }
  try {
    const { tooLarge, body } = await readRequestBodyLimited(req);
    if (tooLarge) {
      res.statusCode = 413;
      res.setHeader("Content-Type", "application/json");
      res.end(JSON.stringify({ detail: "Request payload exceeds 10 MiB proxy limit." }));
      return;
    }
    const { headers, usedInjectedToken, pathQuery } = await buildProxyRequestHeaders(
      req, backendUrl, reqUrl, cliBearerToken, deviceIdentity, onStaleToken
    );
    const targetUrl = `${backendUrl.replace(/\/$/, "")}${pathQuery}`;
    const hasBody = !["GET", "HEAD", "OPTIONS"].includes(req.method || "GET");
    const fetchOpts = { method: req.method, headers, body: hasBody ? body : undefined, redirect: "manual", signal: AbortSignal.timeout(PROXY_TIMEOUT_MS) };
    let upstream = await fetch(targetUrl, fetchOpts);
    if (usedInjectedToken && upstream.status === 401) {
      onStaleToken?.();
      const retryHeaders = { ...headers };
      delete retryHeaders.authorization;
      for (const h of DEVICE_SIG_HEADERS) delete retryHeaders[h];
      upstream = await fetch(targetUrl, { ...fetchOpts, headers: retryHeaders, signal: AbortSignal.timeout(PROXY_TIMEOUT_MS) });
    }
    const buf = Buffer.from(await upstream.arrayBuffer());
    copyUpstreamResponseHeaders(req, res, upstream, buf);
    res.statusCode = upstream.status;
    res.end(buf);
  } catch (err) {
    res.statusCode = 502;
    res.setHeader("Content-Type", "application/json");
    res.end(JSON.stringify({ detail: `Backend proxy error: ${err.message}` }));
  }
}

export function proxyBackendUpgrade(req, socket, head, backendUrl, cliBearerToken = "") {
  if (!isSafeTunnelPath(req.url)) {
    socket.write("HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n");
    socket.destroy();
    return;
  }
  const reqUrl = new URL(req.url || "/", "http://127.0.0.1");
  if (!reqUrl.pathname.startsWith("/ws/")) {
    socket.write("HTTP/1.1 403 Forbidden\r\nConnection: close\r\n\r\n");
    socket.destroy();
    return;
  }
  const target = new URL(backendUrl);
  const isTls = target.protocol === "https:";
  const port = Number(target.port || (isTls ? 443 : 80));
  const targetPath = `${target.pathname.replace(/\/$/, "")}${reqUrl.pathname}${reqUrl.search}`;
  const upstream = isTls
    ? tls.connect({ host: target.hostname, port, servername: target.hostname, rejectUnauthorized: true, minVersion: "TLSv1.2" })
    : net.connect({ host: target.hostname, port });
  upstream.setTimeout(15_000, () => upstream.destroy());

  const abort = () => { socket.destroy(); upstream.destroy(); };
  socket.on("error", abort);
  upstream.on("error", abort);

  upstream.once("connect", () => {
    upstream.setTimeout(0);
    const lines = [
      `GET ${targetPath} HTTP/1.1`,
      `Host: ${target.host}`,
      `Origin: ${target.origin}`,
      `X-Forwarded-For: ${req.socket.remoteAddress || "127.0.0.1"}`,
      "Connection: Upgrade",
      "Upgrade: websocket",
    ];
    for (const h of ["sec-websocket-key", "sec-websocket-version", "sec-websocket-extensions", "sec-websocket-protocol", "authorization", "cookie"]) {
      const cleanVal = sanitizeHeaderValue(req.headers[h]);
      if (cleanVal) lines.push(`${h}: ${cleanVal}`);
    }
    if (!req.headers.authorization && cliBearerToken && !isJwtExpired(cliBearerToken)) {
      const cleanTok = sanitizeHeaderValue(cliBearerToken);
      if (cleanTok) lines.push(`Authorization: Bearer ${cleanTok}`);
    }
    lines.push("", "");
    upstream.write(lines.join("\r\n"));
    if (head && head.length > 0) upstream.write(head);
    upstream.pipe(socket);
    socket.pipe(upstream);
  });
}
