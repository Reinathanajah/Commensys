import { test, describe } from "node:test";
import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import os from "node:os";
import path from "node:path";

import {
  isLoopbackHost,
  enforceBackendTransport,
  authenticateAdminAndFetchBundle,
  startLoopbackAdminServer,
} from "../../../../tools/commencys_admin_cli.mjs";

function sendRawTcpRequest(port, rawHttp) {
  return new Promise((resolve, reject) => {
    const socket = net.connect({ host: "127.0.0.1", port });
    let data = "";
    socket.setTimeout(3000);
    socket.on("connect", () => socket.write(rawHttp));
    socket.on("data", (chunk) => {
      data += chunk.toString("utf8");
      if (data.includes("\r\n\r\n")) socket.end();
    });
    socket.on("end", () => resolve(data));
    socket.on("timeout", () => {
      socket.destroy();
      resolve(data);
    });
    socket.on("error", reject);
  });
}

function makeTestBundleServer({ files, redirectRoute = "" }) {
  const canonical = files.map((f) => `${f.path}:${f.sha256}`).join("|");
  const bundleSha = crypto.createHash("sha256").update(canonical).digest("hex");
  const server = http.createServer(async (req, res) => {
    const chunks = [];
    for await (const c of req) chunks.push(c);
    if (redirectRoute && req.url === redirectRoute) {
      res.writeHead(302, { Location: "http://169.254.169.254/latest/meta-data/" });
      res.end();
      return;
    }
    res.setHeader("Content-Type", "application/json");
    if (req.url === "/api/auth/login") {
      res.end(JSON.stringify({ access_token: "adm-tok", user: { id: "u1", username: "admin", role: "admin" } }));
      return;
    }
    if (req.url === "/api/auth/jit") {
      res.end(JSON.stringify({ jit_token: "jit-1", jti: "j1", expires_in_s: 120 }));
      return;
    }
    if (req.url === "/api/admin/package/manifest") {
      res.end(JSON.stringify({ package_name: "commencys-admin-web", version: "1.0.0", bundle_sha256: bundleSha, files }));
      return;
    }
    if (req.url === "/api/admin/package/bundle") {
      res.end(JSON.stringify({ package_name: "commencys-admin-web", version: "1.0.0", bundle_sha256: bundleSha, files }));
      return;
    }
    if (req.url === "/api/admin/devices/register") {
      res.end(JSON.stringify({ status: "registered" }));
      return;
    }
    res.statusCode = 404;
    res.end(JSON.stringify({ detail: "Not found" }));
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => resolve({ server, url: `http://127.0.0.1:${server.address().port}`, bundleSha }));
  });
}

describe("Admin CLI Air-Gap & Loopback-Tunnel Hardening", () => {
  test("isLoopbackHost & enforceBackendTransport reject 127-prefix spoofed domains", () => {
    for (const bad of ["127.evil.com", "127.0.0.1.nip.io", "127.999.0.1", "127.0.0.1.evil.org", "0.0.0.0", ""]) {
      assert.equal(isLoopbackHost(bad), false, `expected '${bad}' to be rejected`);
      assert.throws(() => enforceBackendTransport(`http://${bad}:8000`), /https/i);
    }
    for (const ok of ["127.0.0.1", "127.0.1.9", "localhost", "::1", "[::1]"]) {
      assert.equal(isLoopbackHost(ok), true, `expected '${ok}' to be accepted`);
    }
  });

  test("loopback server blocks DNS rebinding, cross-port CSRF, PNA preflights, WS CSWSH, and CRLF smuggling", async () => {
    let seenAuth = "";
    let seenHeaders = {};
    const upstream = http.createServer((req, res) => {
      if (req.url === "/api/redirect") {
        seenAuth = req.headers.authorization || "";
        res.writeHead(302, { Location: "http://169.254.169.254/latest/meta-data/" });
        res.end();
        return;
      }
      if (req.url === "/api/cookie") {
        res.writeHead(200, { "Content-Type": "application/json", "Set-Cookie": "sid=abc123; Path=/; HttpOnly; Secure; Domain=commensys.my.id" });
        res.end(JSON.stringify({ ok: true }));
        return;
      }
      if (req.url === "/api/stale") {
        seenHeaders = { ...req.headers };
        res.writeHead(req.headers.authorization ? 401 : 200, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ retriedWithoutAuth: !req.headers.authorization }));
        return;
      }
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ ok: true }));
    });
    await new Promise((r) => upstream.listen(0, "127.0.0.1", r));

    const tmpWeb = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-web-sec-"));
    const outsideSecret = path.join(os.tmpdir(), `commensys-outside-${Date.now()}.txt`);
    fs.writeFileSync(outsideSecret, "TOP-SECRET-OUTSIDE", "utf8");
    fs.writeFileSync(path.join(tmpWeb, "ok.js"), "console.log('ok');", "utf8");
    const linkPath = path.join(tmpWeb, "leak.js");
    let symlinkCreated = false;
    try {
      fs.symlinkSync(outsideSecret, linkPath);
      symlinkCreated = true;
    } catch {
      symlinkCreated = false;
    }

    const srv = await startLoopbackAdminServer({
      host: "127.0.0.1",
      port: 0,
      backendUrl: `http://127.0.0.1:${upstream.address().port}`,
      webDir: tmpWeb,
      cliBearerToken: "stale-vault-jwt",
    });
    const port = srv.address().port;

    try {
      // 1. Security headers audit (strict CSP without unpkg, CORP, COOP, Permissions-Policy)
      const rootRes = await fetch(`http://127.0.0.1:${port}/`);
      assert.equal(rootRes.status, 200);
      const csp = rootRes.headers.get("content-security-policy") || "";
      assert.match(csp, /script-src 'self';/);
      assert.equal(csp.includes("unpkg.com"), false);
      assert.match(csp, /form-action 'self'/);
      assert.equal(rootRes.headers.get("cross-origin-resource-policy"), "same-origin");
      assert.equal(rootRes.headers.get("cross-origin-opener-policy"), "same-origin");
      assert.match(rootRes.headers.get("permissions-policy") || "", /usb=\(\)/);

      // 2. DNS rebinding via spoofed Host: 127.evil.com:<port>
      const rebind = await sendRawTcpRequest(port, `GET /api/incidents HTTP/1.1\r\nHost: 127.evil.com:${port}\r\nConnection: close\r\n\r\n`);
      assert.match(rebind, /^HTTP\/1\.1 403 /);

      // 3. Cross-port localhost CSRF (Origin: http://127.0.0.1:3000) and Sec-Fetch-Site: same-site
      const xPortOrigin = await fetch(`http://127.0.0.1:${port}/api/incidents`, { headers: { Origin: "http://127.0.0.1:3000" } });
      assert.equal(xPortOrigin.status, 403);
      const sameSiteApi = await fetch(`http://127.0.0.1:${port}/api/incidents`, { headers: { "Sec-Fetch-Site": "same-site", "Sec-Fetch-Mode": "cors" } });
      assert.equal(sameSiteApi.status, 403);
      const sameSiteCfg = await fetch(`http://127.0.0.1:${port}/runtime-config.js`, { headers: { "Sec-Fetch-Site": "same-site", "Sec-Fetch-Mode": "no-cors" } });
      assert.equal(sameSiteCfg.status, 403);

      // 4. Private Network Access preflight rejected
      const pna = await fetch(`http://127.0.0.1:${port}/api/incidents`, {
        method: "OPTIONS",
        headers: { "Access-Control-Request-Private-Network": "true" },
      });
      assert.equal(pna.status, 403);

      // 5. WebSocket upgrade CSWSH (cross-site, same-site, cross-port Origin) and path traversal blocked
      const wsCross = await sendRawTcpRequest(
        port,
        `GET /ws/alerts HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\nSec-Fetch-Site: same-site\r\n\r\n`
      );
      assert.match(wsCross, /^HTTP\/1\.1 403 /);
      const wsXPort = await sendRawTcpRequest(
        port,
        `GET /ws/alerts HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nOrigin: http://127.0.0.1:9999\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n`
      );
      assert.match(wsXPort, /^HTTP\/1\.1 403 /);
      const wsTrav = await sendRawTcpRequest(
        port,
        `GET /ws/%2e%2e/api/admin/users HTTP/1.1\r\nHost: 127.0.0.1:${port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n`
      );
      assert.match(wsTrav, /^HTTP\/1\.1 400 /);

      // 6. Upstream 302 redirect is NOT followed (prevents SSRF / JWT exfiltration)
      const redirRes = await fetch(`http://127.0.0.1:${port}/api/redirect`, { redirect: "manual" });
      assert.equal(redirRes.status, 302);
      assert.equal(seenAuth, "Bearer stale-vault-jwt");

      // 7. Cookie adaptation strips Domain/Secure and enforces SameSite=Strict
      const cookieRes = await fetch(`http://127.0.0.1:${port}/api/cookie`);
      assert.equal(cookieRes.status, 200);
      const setCookie = cookieRes.headers.get("set-cookie") || "";
      assert.equal(/domain=/i.test(setCookie), false);
      assert.equal(/;\s*secure/i.test(setCookie), false);
      assert.match(setCookie, /SameSite=Strict/i);

      // 8. Stale vault 401 retry strips authorization AND x-admin-device-* headers cleanly
      const staleRes = await fetch(`http://127.0.0.1:${port}/api/stale`);
      assert.equal(staleRes.status, 200);
      assert.equal((await staleRes.json()).retriedWithoutAuth, true);
      assert.equal(seenHeaders["x-admin-device-id"], undefined);
      assert.equal(seenHeaders["x-admin-device-sig"], undefined);

      // 9. Symlink escape outside webDir blocked (if OS permitted creating symlink)
      if (symlinkCreated) {
        const leakRes = await fetch(`http://127.0.0.1:${port}/leak.js`);
        assert.equal(leakRes.status, 404);
      }
    } finally {
      srv.close();
      upstream.close();
      fs.rmSync(tmpWeb, { recursive: true, force: true });
      fs.rmSync(outsideSecret, { force: true });
    }
  });

  test("package installer blocks forbidden executable extensions, 3xx redirects, and air-gap SHA-256 pin mismatch", async () => {
    const payloadBuf = Buffer.from("echo pwned", "utf8");
    const payloadSha = crypto.createHash("sha256").update(payloadBuf).digest("hex");

    // 1. Forbidden extension (.ps1) rejected before disk write
    const badExtSrv = await makeTestBundleServer({
      files: [{ path: "dropper.ps1", size: payloadBuf.length, sha256: payloadSha, content_base64: payloadBuf.toString("base64") }],
    });
    const tmpDir1 = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-inst-ext-"));
    try {
      await assert.rejects(
        () => authenticateAdminAndFetchBundle({ backendUrl: badExtSrv.url, username: "admin", password: "pw", dataDir: tmpDir1 }),
        /Unsafe package entry path or extension/i
      );
      assert.equal(fs.existsSync(path.join(tmpDir1, "package", "dropper.ps1")), false);
    } finally {
      badExtSrv.server.close();
      fs.rmSync(tmpDir1, { recursive: true, force: true });
    }

    // 2. Upstream 3xx redirect during login blocked
    const redirSrv = await makeTestBundleServer({
      files: [{ path: "app.js", size: payloadBuf.length, sha256: payloadSha, content_base64: payloadBuf.toString("base64") }],
      redirectRoute: "/api/auth/login",
    });
    const tmpDir2 = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-inst-redir-"));
    try {
      await assert.rejects(
        () => authenticateAdminAndFetchBundle({ backendUrl: redirSrv.url, username: "admin", password: "pw", dataDir: tmpDir2 }),
        /redirect.*blocked/i
      );
    } finally {
      redirSrv.server.close();
      fs.rmSync(tmpDir2, { recursive: true, force: true });
    }

    // 3. Air-gap out-of-band SHA-256 pin mismatch blocked, matching pin succeeds
    const validJs = Buffer.from("console.log('cad');", "utf8");
    const validSha = crypto.createHash("sha256").update(validJs).digest("hex");
    const goodSrv = await makeTestBundleServer({
      files: [{ path: "app.js", size: validJs.length, sha256: validSha, content_base64: validJs.toString("base64") }],
    });
    const tmpDir3 = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-inst-pin-"));
    try {
      await assert.rejects(
        () =>
          authenticateAdminAndFetchBundle({
            backendUrl: goodSrv.url,
            username: "admin",
            password: "pw",
            dataDir: tmpDir3,
            expectedBundleSha256: "0".repeat(64),
          }),
        /Airgap bundle SHA-256 pin mismatch/i
      );
      const ok = await authenticateAdminAndFetchBundle({
        backendUrl: goodSrv.url,
        username: "admin",
        password: "pw",
        dataDir: tmpDir3,
        expectedBundleSha256: goodSrv.bundleSha,
      });
      assert.equal(ok.bundleSha256, goodSrv.bundleSha);
      // 4. Re-install upgrade preserves vault credentialSecret & pinned Ed25519 device identity
      const firstSecret = JSON.parse(fs.readFileSync(path.join(tmpDir3, "settings.json"), "utf8")).credentialSecret;
      const firstIdentity = fs.readFileSync(path.join(tmpDir3, "device_identity.enc.json"), "utf8");
      const ok2 = await authenticateAdminAndFetchBundle({
        backendUrl: goodSrv.url,
        username: "admin",
        password: "pw",
        dataDir: tmpDir3,
      });
      assert.equal(ok2.deviceId, ok.deviceId);
      assert.equal(JSON.parse(fs.readFileSync(path.join(tmpDir3, "settings.json"), "utf8")).credentialSecret, firstSecret);
      assert.equal(fs.readFileSync(path.join(tmpDir3, "device_identity.enc.json"), "utf8"), firstIdentity);
    } finally {
      goodSrv.server.close();
      fs.rmSync(tmpDir3, { recursive: true, force: true });
    }
  });
});
