import { test, describe } from "node:test";
import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

import {
  isLoopbackHost,
  hashPasswordScrypt,
  verifyPasswordScrypt,
  encryptFlowsCredentials,
  decryptFlowsCredentials,
  authenticateAdminAndFetchBundle,
  startLoopbackAdminServer,
} from "../../../../tools/commencys_admin_cli.mjs";

const require = createRequire(import.meta.url);
const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, "../../../..");

const sanitizeMod = require("../../../../web/src/core/sanitize.js");

function runCliSubprocess(args, stdinText) {
  return new Promise((resolve) => {
    const child = spawn(
      process.execPath,
      [path.join(REPO_ROOT, "tools", "commencys_admin_cli.mjs"), ...args],
      { stdio: ["pipe", "pipe", "pipe"] }
    );
    let stdout = "";
    let stderr = "";
    child.stdout.on("data", (d) => {
      stdout += d.toString("utf8");
    });
    child.stderr.on("data", (d) => {
      stderr += d.toString("utf8");
    });
    child.on("close", (code) => {
      resolve({ code, stdout, stderr });
    });
    if (stdinText !== undefined) {
      child.stdin.write(stdinText);
    }
    child.stdin.end();
  });
}

function startMockAdminBackend() {
  const sampleHtml = Buffer.from("<html><body>CAD</body></html>", "utf8");
  const sampleSha = crypto.createHash("sha256").update(sampleHtml).digest("hex");
  const canonical = `cad.html:${sampleSha}`;
  const bundleSha = crypto.createHash("sha256").update(canonical).digest("hex");
  const validJit = "jit-once-token";
  let jitUsed = false;

  const server = http.createServer(async (req, res) => {
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const bodyText = Buffer.concat(chunks).toString("utf8");
    const jsonBody = bodyText ? JSON.parse(bodyText) : {};

    res.setHeader("Content-Type", "application/json");

    if (req.url === "/api/auth/login" && req.method === "POST") {
      const loginId = jsonBody.username_or_email || jsonBody.username;
      if (loginId === "The-Chosen-One" && jsonBody.password === "J0sh_j*l3K_G4nt3ng") {
        res.statusCode = 200;
        res.end(
          JSON.stringify({
            access_token: "admin-jwt-token",
            user: { id: "usr_adm_test01", username: "The-Chosen-One", role: "admin" },
          })
        );
        return;
      }
      if (loginId === "wahibjosh" && jsonBody.password === "joshwahib") {
        res.statusCode = 200;
        res.end(
          JSON.stringify({
            access_token: "reporter-jwt-token",
            user: { id: "usr_reporter", username: "wahibjosh", role: "reporter" },
          })
        );
        return;
      }
      res.statusCode = 401;
      res.end(JSON.stringify({ detail: "Invalid credentials" }));
      return;
    }

    if (req.url === "/api/auth/jit" && req.method === "POST") {
      if (req.headers.authorization !== "Bearer admin-jwt-token" || jsonBody.password !== "J0sh_j*l3K_G4nt3ng") {
        res.statusCode = 403;
        res.end(JSON.stringify({ detail: "Admin verification failed" }));
        return;
      }
      res.statusCode = 200;
      res.end(JSON.stringify({ jit_token: validJit, jti: "jti-1", expires_in_s: 120 }));
      return;
    }

    if (req.url === "/api/admin/package/manifest" && req.method === "GET") {
      res.statusCode = 200;
      res.end(
        JSON.stringify({
          package_name: "commencys-admin-web",
          version: "0.2.0-nodered",
          file_count: 1,
          bundle_sha256: bundleSha,
          files: [{ path: "cad.html", size: sampleHtml.length, sha256: sampleSha }],
        })
      );
      return;
    }

    if (req.url === "/api/admin/package/bundle" && req.method === "GET") {
      if (jitUsed || req.headers["x-jit-token"] !== validJit) {
        res.statusCode = 403;
        res.end(JSON.stringify({ detail: "JIT token invalid or replayed" }));
        return;
      }
      jitUsed = true;
      res.statusCode = 200;
      res.end(
        JSON.stringify({
          package_name: "commencys-admin-web",
          version: "0.2.0-nodered",
          file_count: 1,
          bundle_sha256: bundleSha,
          files: [
            {
              path: "cad.html",
              size: sampleHtml.length,
              sha256: sampleSha,
              content_base64: sampleHtml.toString("base64"),
            },
          ],
          default_flows: {
            schema: "commensys-nodered-flows-v1",
            policy: { laya_base_url: "http://127.0.0.1:8000", strict_admin_auth: false },
            nodes: [{ id: "node-admin-gateway", status: "active" }],
          },
        })
      );
      return;
    }

    res.statusCode = 404;
    res.end(JSON.stringify({ detail: "Not found" }));
  });

  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      const addr = server.address();
      resolve({ server, url: `http://127.0.0.1:${addr.port}`, bundleSha });
    });
  });
}

describe("Bagian 8 Admin CLI, Node-RED Security Package & Frontend Topology", () => {
  test("Loopback check, scrypt hashing, and AES-256-GCM credential encryption work", () => {
    assert.equal(isLoopbackHost("127.0.0.1"), true);
    assert.equal(isLoopbackHost("localhost"), true);
    assert.equal(isLoopbackHost("0.0.0.0"), false);

    const hashed = hashPasswordScrypt("J0sh_j*l3K_G4nt3ng");
    assert.ok(hashed.startsWith("scrypt$"));
    assert.equal(verifyPasswordScrypt("J0sh_j*l3K_G4nt3ng", hashed), true);
    assert.equal(verifyPasswordScrypt("wrongpw", hashed), false);

    const secret = "cred-secret-key-2026";
    const enc = encryptFlowsCredentials({ layaApiKey: "top-secret-key" }, secret);
    assert.equal(enc.alg, "aes-256-gcm");
    assert.equal(enc.$.includes("top-secret-key"), false);
    assert.deepEqual(decryptFlowsCredentials(enc, secret), { layaApiKey: "top-secret-key" });
  });

  test("CLI rejects non-loopback host, prompts credentials interactively, rejects reporter, and installs protected admin bundle", async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-cli-08-"));
    const mock = await startMockAdminBackend();
    try {
      // 1. Refuse non-loopback bind host
      const badHost = await runCliSubprocess(
        ["serve", "--host", "0.0.0.0", "--backend", mock.url, "--dir", tmpDir],
        "The-Chosen-One\nJ0sh_j*l3K_G4nt3ng\n"
      );
      assert.notEqual(badHost.code, 0);
      assert.match(badHost.stderr, /127\.0\.0\.1|loopback/i);

      // 2. Non-admin account is denied access after prompting username : / password :
      const nonAdmin = await runCliSubprocess(
        ["install", "--backend", mock.url, "--dir", tmpDir],
        "wahibjosh\njoshwahib\n"
      );
      assert.notEqual(nonAdmin.code, 0);
      assert.match(nonAdmin.stdout, /username :/);
      assert.match(nonAdmin.stdout, /password :/);
      assert.match(nonAdmin.stderr, /admin/i);

      // 3. Valid admin prompts username : / password : -> verifies JIT + SHA-256 -> writes settings.json, flows.json, flows_cred.json
      const okInstall = await runCliSubprocess(
        ["install", "--backend", mock.url, "--dir", tmpDir],
        "The-Chosen-One\nJ0sh_j*l3K_G4nt3ng\n"
      );
      assert.equal(okInstall.code, 0, okInstall.stderr);
      assert.match(okInstall.stdout, /username :/);
      assert.match(okInstall.stdout, /password :/);

      const settings = JSON.parse(fs.readFileSync(path.join(tmpDir, "settings.json"), "utf8"));
      assert.equal(settings.uiHost, "127.0.0.1");
      assert.equal(settings.bundleSha256, mock.bundleSha);
      assert.equal(settings.adminAuth.users[0].username, "The-Chosen-One");
      assert.equal(verifyPasswordScrypt("J0sh_j*l3K_G4nt3ng", settings.adminAuth.users[0].password), true);

      const flowsCred = JSON.parse(fs.readFileSync(path.join(tmpDir, "flows_cred.json"), "utf8"));
      assert.equal(flowsCred.alg, "aes-256-gcm");
      const decryptedCreds = decryptFlowsCredentials(flowsCred, settings.credentialSecret);
      assert.equal(decryptedCreds.adminUser, "The-Chosen-One");
      assert.equal(fs.existsSync(path.join(tmpDir, "package", "cad.html")), true);
    } finally {
      mock.server.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  test("authenticateAdminAndFetchBundle enforces strict admin role in unit call", async () => {
    const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-cli-unit-"));
    const mock = await startMockAdminBackend();
    try {
      await assert.rejects(
        () =>
          authenticateAdminAndFetchBundle({
            backendUrl: mock.url,
            username: "wahibjosh",
            password: "joshwahib",
            dataDir: tmpDir,
          }),
        /admin/i
      );
    } finally {
      mock.server.close();
      fs.rmSync(tmpDir, { recursive: true, force: true });
    }
  });

  test("Frontend sanitize.js & cad_security_graph.js escape XSS/CSV formulas and render live SVG Topology Graph", () => {
    assert.equal(
      sanitizeMod.escapeHtml('<script>alert("xss")</script>'),
      "&lt;script&gt;alert(&quot;xss&quot;)&lt;/script&gt;"
    );
    assert.equal(sanitizeMod.sanitizeUrl("javascript:alert(1)"), "#");
    assert.equal(sanitizeMod.sanitizeUrl("https://commensys.ui.ac.id/cad"), "https://commensys.ui.ac.id/cad");
    assert.equal(sanitizeMod.sanitizeCsvCell("=CMD|'/C calc'!A0"), "'=CMD|'/C calc'!A0");

    // Load cad_security_graph.js in global context with escapeHtml present
    globalThis.escapeHtml = sanitizeMod.escapeHtml;
    const graphMod = require("../../../../web/src/cad/cad_security_graph.js");
    graphMod.state.graph = {
      nodes: [
        { id: "user:1", kind: "user_reporter", label: '<img src=x onerror="alert(1)">', status: "online" },
        { id: "gateway:admin", kind: "gateway", label: "Admin Gateway", status: "active" },
      ],
      edges: [{ from: "user:1", to: "gateway:admin", relation: "AUTHENTICATED_TO" }],
      flows: { policy: { strict_admin_auth: true } },
    };

    const panelHtml = graphMod.renderSecurityAndTopologyPanel();
    assert.match(panelHtml, /id="cad-topology-svg"/);
    assert.match(panelHtml, /Loopback Guard/);
    assert.match(panelHtml, /Strict Auth: ON/);
    assert.equal(panelHtml.includes("<img src=x"), false);
    assert.equal(panelHtml.includes("&lt;img src=x"), true);

    const explorerHtml = graphMod.renderAuditExplorerControls();
    assert.match(explorerHtml, /id="cad-audit-explorer-controls"/);
    assert.match(explorerHtml, /id="btn-audit-export-csv"/);
    assert.match(explorerHtml, /<label for="input-audit-search"/);
    assert.match(panelHtml, /tabindex="0"/);
  });

  test("Modular Bagian 08 JS/CLI files obey LOC ceiling, GCM rejects tampered tags, and loopback serves '/' without index.html", async () => {
    const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../../..");
    assert.equal(fs.existsSync(path.join(repoRoot, "web", "index.html")), false);

    const modularFiles = [
      "tools/commencys_admin_cli.mjs",
      "tools/admin_cli/crypto_vault.mjs",
      "tools/admin_cli/prompts.mjs",
      "tools/admin_cli/package_installer.mjs",
      "tools/admin_cli/loopback_server.mjs",
      "web/src/core/security.js",
      "web/src/core/security/session_store.js",
      "web/src/core/security/auth_client.js",
      "web/src/cad/cad_security_graph.js",
      "web/src/cad/security/admin_controls_view.js",
      "web/src/cad/security/security_graph_view.js",
      "web/src/cad/security/rate_limit_monitor.js",
      "web/src/cad/security/audit_explorer_view.js",
      "web/src/cad/security/security_events.js",
    ];
    for (const rel of modularFiles) {
      const lines = fs.readFileSync(path.join(repoRoot, rel), "utf8").split(/\r?\n/).length;
      assert.equal(lines <= 350, true, `${rel} exceeded 350 LOC cohesion ceiling (${lines})`);
    }

    const enc = encryptFlowsCredentials({ secret: "vs02-key" }, "master-secret");
    const [nonceHex, ctHex, tagHex] = enc.$.split(":");
    const tamperedTag = `${nonceHex}:${ctHex}:${"00".repeat(16)}`;
    assert.throws(() => decryptFlowsCredentials({ $: tamperedTag }, "master-secret"));
    assert.equal(tagHex.length, 32);

    const sanMod = require("../../../../web/src/core/sanitize.js");
    assert.equal(sanMod.sanitizeUrl("//evil.example.org/phish"), "#");
    assert.equal(sanMod.sanitizeUrl("/api/media/item-1"), "/api/media/item-1");

    const secMod = require("../../../../web/src/core/security.js");
    assert.equal(typeof secMod.getSessionState, "function");
    assert.match(secMod.computeFingerprint(), /^web-/);

    const server = await startLoopbackAdminServer({ host: "127.0.0.1", port: 0, backendUrl: "http://127.0.0.1:1" });
    try {
      const port = server.address().port;
      const entryRes = await fetch(`http://127.0.0.1:${port}/`);
      assert.equal(entryRes.status, 200);
      assert.equal(entryRes.headers.get("strict-transport-security"), null);
      assert.equal(entryRes.headers.get("x-content-type-options"), "nosniff");
      const htmlBody = await entryRes.text();
      assert.match(htmlBody, /id="view-admin"/);
      assert.match(htmlBody, /name="description"/);
      assert.match(htmlBody, /security_graph_view\.js/);
    } finally {
      server.close();
    }
  });

  test("proxyBackendRequest recomputes Content-Length on gzip-decompressed upstream JSON payloads", async () => {
    const http = require("node:http");
    const zlib = require("node:zlib");
    const sample = JSON.stringify(Array.from({ length: 40 }, (_, idx) => ({ id: `INC-${idx}`, title: "Pohon tumbang panjang untuk uji gzip" })));
    const gz = zlib.gzipSync(Buffer.from(sample, "utf8"));
    const upstream = http.createServer((_req, res) => {
      res.writeHead(200, { "Content-Type": "application/json", "Content-Encoding": "gzip", "Content-Length": String(gz.length) });
      res.end(gz);
    });
    await new Promise((r) => upstream.listen(0, "127.0.0.1", r));
    const srv = await startLoopbackAdminServer({ host: "127.0.0.1", port: 0, backendUrl: `http://127.0.0.1:${upstream.address().port}` });
    try {
      const res = await fetch(`http://127.0.0.1:${srv.address().port}/api/incidents`);
      assert.equal(res.status, 200);
      assert.equal(Number(res.headers.get("content-length")), Buffer.byteLength(sample, "utf8"));
      const parsed = await res.json();
      assert.equal(parsed.length, 40);
    } finally {
      srv.close();
      upstream.close();
    }
  });
});

