import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

import {
  authenticateAdminAndFetchBundle,
  decryptFlowsCredentials,
  enforceBackendTransport,
  encryptFlowsCredentials,
  hashPasswordScrypt,
  isLoopbackHost,
  parseArgs,
  startLoopbackAdminServer,
  verifyPasswordScrypt,
} from "../../../../tools/commencys_admin_cli.mjs";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, "../../../..");
const CLI_PATH = path.join(REPO_ROOT, "tools/commencys_admin_cli.mjs");
const WEB_DIR = path.join(REPO_ROOT, "web");

function runCliSubprocess(args, stdinText = "") {
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, [CLI_PATH, ...args], {
      cwd: REPO_ROOT,
      stdio: ["pipe", "pipe", "pipe"],
    });
    let stdout = "";
    let stderr = "";
    const timer = setTimeout(() => {
      child.kill("SIGKILL");
      reject(new Error(`CLI timed out after 5000ms: ${args.join(" ")}`));
    }, 5000);
    child.stdout.on("data", (chunk) => { stdout += chunk.toString("utf8"); });
    child.stderr.on("data", (chunk) => { stderr += chunk.toString("utf8"); });
    child.on("error", (err) => { clearTimeout(timer); reject(err); });
    child.on("close", (code) => { clearTimeout(timer); resolve({ code, stdout, stderr }); });
    if (stdinText) {
      child.stdin.write(stdinText);
    }
    child.stdin.end();
  });
}

function buildMockBundlePayload({ corruptFileSha = false } = {}) {
  const sampleFiles = [
    { path: "app.js", content: fs.readFileSync(path.join(WEB_DIR, "app.js")) },
    { path: "src/core/security.js", content: fs.readFileSync(path.join(WEB_DIR, "src/core/security.js")) },
  ];
  const manifestFiles = [];
  const bundleFiles = [];
  const parts = [];
  for (const item of sampleFiles) {
    const realSha = crypto.createHash("sha256").update(item.content).digest("hex");
    manifestFiles.push({ path: item.path, size: item.content.length, sha256: realSha });
    bundleFiles.push({
      path: item.path,
      size: item.content.length,
      sha256: corruptFileSha && item.path === "app.js" ? "0".repeat(64) : realSha,
      content_base64: item.content.toString("base64"),
    });
    parts.push(`${item.path}:${realSha}`);
  }
  const bundleSha = crypto.createHash("sha256").update(parts.join("|")).digest("hex");
  return { manifestFiles, bundleFiles, bundleSha };
}

function startMockBackendServer({ role = "admin", corruptFileSha = false, corruptHmac = false } = {}) {
  const { manifestFiles, bundleFiles, bundleSha } = buildMockBundlePayload({ corruptFileSha });
  const bundleHmac = crypto.createHmac("sha256", "mock-hmac-secret").update(bundleSha).digest("hex");
  const receivedHeaders = [];
  const server = http.createServer(async (req, res) => {
    const reqUrl = new URL(req.url || "/", "http://127.0.0.1");
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const bodyText = Buffer.concat(chunks).toString("utf8");
    const body = bodyText ? JSON.parse(bodyText) : {};
    receivedHeaders.push({ path: reqUrl.pathname, headers: req.headers });

    res.setHeader("Content-Type", "application/json");
    if (reqUrl.pathname === "/api/auth/login" && req.method === "POST") {
      if (body.username_or_email === "The-Chosen-One" && body.password === "J0sh_j*l3K_G4nt3ng") {
        res.end(JSON.stringify({ access_token: "tok-admin", user: { id: "u-admin", username: "The-Chosen-One", role } }));
        return;
      }
      res.statusCode = 401;
      res.end(JSON.stringify({ detail: "Invalid credentials" }));
      return;
    }
    if (reqUrl.pathname === "/api/auth/jit" && req.method === "POST") {
      res.end(JSON.stringify({ jit_token: "jit-one-time", expires_in: 60 }));
      return;
    }
    if (reqUrl.pathname === "/api/admin/package/manifest") {
      res.end(JSON.stringify({ package_name: "commencys-cad-web", version: "1.0.0", bundle_sha256: bundleSha, hmac_signature: bundleHmac, files: manifestFiles }));
      return;
    }
    if (reqUrl.pathname === "/api/admin/package/bundle") {
      if (req.headers["x-jit-token"] !== "jit-one-time") {
        res.statusCode = 403;
        res.end(JSON.stringify({ detail: "JIT required" }));
        return;
      }
      res.end(JSON.stringify({
        package_name: "commencys-cad-web",
        version: "1.0.0",
        bundle_sha256: bundleSha,
        hmac_signature: corruptHmac ? "f".repeat(64) : bundleHmac,
        files: bundleFiles,
        default_flows: { schema: "commensys-nodered-flows-v1", policy: { laya_base_url: "http://127.0.0.1:11434" }, nodes: [] },
      }));
      return;
    }
    if (reqUrl.pathname === "/api/admin/security/status") {
      res.end(JSON.stringify({ mode: "nodered-loopback-guarded", strict_admin_auth: false, remote_freeze: false, laya_enabled: true }));
      return;
    }
    if (reqUrl.pathname === "/api/admin/graph") {
      res.end(JSON.stringify({ summary: { total_nodes: 3, total_edges: 2, incidents: 1 }, nodes: [], edges: [] }));
      return;
    }
    if (reqUrl.pathname === "/api/audit/query") {
      res.end(JSON.stringify({ total: 1, chain_valid: true, items: [{ action: "auth_login", actor: "admin:u-admin" }] }));
      return;
    }
    if (reqUrl.pathname === "/api/media/cli-protected") {
      if (req.headers.authorization !== "Bearer tok-admin") {
        res.statusCode = 401;
        res.end(JSON.stringify({ detail: "Auth required" }));
        return;
      }
      res.end(JSON.stringify({ ok: true, via: "cli-vault" }));
      return;
    }
    if (reqUrl.pathname === "/api/health") {
      res.end(JSON.stringify({ status: "ok", proxied_xff: req.headers["x-forwarded-for"] || null }));
      return;
    }
    res.statusCode = 404;
    res.end(JSON.stringify({ detail: "Not found" }));
  });

  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => {
      const addr = server.address();
      resolve({ server, backendUrl: `http://127.0.0.1:${addr.port}`, receivedHeaders });
    });
  });
}

test("crypto_vault: loopback check, scrypt password hashing, and AES-256-GCM tamper detection", () => {
  assert.equal(isLoopbackHost("127.0.0.1"), true);
  assert.equal(isLoopbackHost("127.0.1.9"), true);
  assert.equal(isLoopbackHost("localhost"), true);
  assert.equal(isLoopbackHost("::1"), true);
  assert.equal(isLoopbackHost("0.0.0.0"), false);
  assert.equal(isLoopbackHost("192.168.1.10"), false);

  const pwHash = hashPasswordScrypt("J0sh_j*l3K_G4nt3ng");
  assert.ok(pwHash.startsWith("scrypt$"));
  assert.equal(verifyPasswordScrypt("J0sh_j*l3K_G4nt3ng", pwHash), true);
  assert.equal(verifyPasswordScrypt("wrongpw", pwHash), false);

  const secret = "commensys-nodered-vault-2026";
  const envelope = encryptFlowsCredentials({ layaBaseUrl: "http://127.0.0.1:11434", token: "abc" }, secret);
  assert.equal(envelope.alg, "aes-256-gcm");
  assert.equal(envelope.v, 1);
  assert.deepEqual(decryptFlowsCredentials(envelope, secret), { layaBaseUrl: "http://127.0.0.1:11434", token: "abc" });
  assert.throws(() => decryptFlowsCredentials(envelope, "wrong-secret"));

  const [nonceHex, dataHex, tagHex] = envelope.$.split(":");
  const badTag = (tagHex.startsWith("00") ? "ff" : "00").repeat(16);
  assert.throws(() => decryptFlowsCredentials({ ...envelope, $: `${nonceHex}:${dataHex}:${badTag}` }, secret));

  const parsed = parseArgs(["serve", "--host", "127.0.0.1", "--port", "1880", "--allow-non-loopback"]);
  assert.equal(parsed.command, "serve");
  assert.equal(parsed.flags.host, "127.0.0.1");
  assert.equal(parsed.flags["allow-non-loopback"], true);
});

test("CLI install, hash-pw, status, graph, audit & rejection of non-admin or tampered bundles", async () => {
  const { server, backendUrl } = await startMockBackendServer({ role: "admin" });
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-cli-08-"));
  try {
    // 1. hash-pw subprocess via stdin
    const hashRes = await runCliSubprocess(["hash-pw"], "J0sh_j*l3K_G4nt3ng\n");
    assert.equal(hashRes.code, 0, hashRes.stderr);
    assert.match(hashRes.stdout.trim(), /^scrypt\$[0-9a-f]+\$[0-9a-f]+$/);

    // 2. interactive install prompts `username :` & `password :`, verifies SHA-256, and writes settings/flows/cred
    const dataDir = path.join(tmpDir, "nodered-admin");
    const installRes = await runCliSubprocess(
      ["install", "--backend", backendUrl, "--dir", dataDir],
      "The-Chosen-One\nJ0sh_j*l3K_G4nt3ng\n"
    );
    assert.equal(installRes.code, 0, `stderr=${installRes.stderr}\nstdout=${installRes.stdout}`);
    assert.ok(installRes.stdout.includes("username :"));
    assert.ok(installRes.stdout.includes("password :"));

    const settings = JSON.parse(fs.readFileSync(path.join(dataDir, "settings.json"), "utf8"));
    const flows = JSON.parse(fs.readFileSync(path.join(dataDir, "flows.json"), "utf8"));
    const flowsCred = JSON.parse(fs.readFileSync(path.join(dataDir, "flows_cred.json"), "utf8"));
    assert.equal(settings.uiHost, "127.0.0.1");
    assert.equal(settings.backendUrl, backendUrl);
    assert.equal(verifyPasswordScrypt("J0sh_j*l3K_G4nt3ng", settings.adminAuth.users[0].password), true);
    assert.equal(flows.schema, "commensys-nodered-flows-v1");
    assert.equal(decryptFlowsCredentials(flowsCred, settings.credentialSecret).adminUser, "The-Chosen-One");
    assert.equal(fs.existsSync(path.join(dataDir, "package/src/core/security.js")), true);

    // 2b. Cross-language Node AES-256-GCM <-> Python cred_vault decrypt parity
    const pyBin = [
      path.join(REPO_ROOT, ".venv/Scripts/python.exe"),
      path.join(REPO_ROOT, ".venv/bin/python"),
      "python3",
      "python",
    ].find((cand) => {
      if (cand.includes(path.sep) && !fs.existsSync(cand)) return false;
      return spawnSync(cand, ["--version"], { stdio: "ignore" }).status === 0;
    }) || "python";
    const pyCheck = await new Promise((resolve) => {
      const p = spawn(pyBin, ["-B", "-c", "import json,sys; from backend.app.admin import decrypt_credentials; d=decrypt_credentials(json.loads(sys.argv[1]), sys.argv[2]); assert d['adminUser']=='The-Chosen-One'", JSON.stringify(flowsCred), settings.credentialSecret], { cwd: REPO_ROOT, stdio: ["ignore", "pipe", "pipe"] });
      let err = "";
      p.stderr.on("data", (c) => { err += c.toString(); });
      p.on("error", (e) => resolve({ code: 1, err: e.message }));
      p.on("close", (code) => resolve({ code, err }));
    });
    assert.equal(pyCheck.code, 0, `Python cross-decrypt failed: ${pyCheck.err}`);

    // 3. status, graph, audit CLI commands
    for (const [cmd, expectedKey] of [
      ["status", "nodered-loopback-guarded"],
      ["graph", "total_nodes"],
      ["audit", "chain_valid"],
    ]) {
      const res = await runCliSubprocess([cmd, "--backend", backendUrl, "--username", "The-Chosen-One", "--password", "J0sh_j*l3K_G4nt3ng"]);
      assert.equal(res.code, 0, `${cmd} failed: ${res.stderr}`);
      assert.ok(res.stdout.includes(expectedKey), `${cmd} missing ${expectedKey}: ${res.stdout}`);
    }
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
    await new Promise((r) => server.close(r));
  }

  // 4. Reject non-admin account
  const nonAdminSrv = await startMockBackendServer({ role: "reporter" });
  const tmpNonAdmin = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-cli-na-"));
  try {
    await assert.rejects(
      () => authenticateAdminAndFetchBundle({
        backendUrl: nonAdminSrv.backendUrl,
        username: "The-Chosen-One",
        password: "J0sh_j*l3K_G4nt3ng",
        dataDir: tmpNonAdmin,
      }),
      /admin/i
    );
  } finally {
    fs.rmSync(tmpNonAdmin, { recursive: true, force: true });
    await new Promise((r) => nonAdminSrv.server.close(r));
  }

  // 5. Reject SHA-256 mismatch
  const tamperedSrv = await startMockBackendServer({ role: "admin", corruptFileSha: true });
  const tmpTamper = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-cli-badsha-"));
  try {
    await assert.rejects(
      () => authenticateAdminAndFetchBundle({
        backendUrl: tamperedSrv.backendUrl,
        username: "The-Chosen-One",
        password: "J0sh_j*l3K_G4nt3ng",
        dataDir: tmpTamper,
      }),
      /integrity/i
    );
  } finally {
    fs.rmSync(tmpTamper, { recursive: true, force: true });
    await new Promise((r) => tamperedSrv.server.close(r));
  }

  // 6. Reject HMAC mismatch
  const badHmacSrv = await startMockBackendServer({ role: "admin", corruptHmac: true });
  const tmpBadHmac = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-cli-badhmac-"));
  try {
    await assert.rejects(
      () => authenticateAdminAndFetchBundle({
        backendUrl: badHmacSrv.backendUrl,
        username: "The-Chosen-One",
        password: "J0sh_j*l3K_G4nt3ng",
        dataDir: tmpBadHmac,
      }),
      /HMAC/i
    );
  } finally {
    fs.rmSync(tmpBadHmac, { recursive: true, force: true });
    await new Promise((r) => badHmacSrv.server.close(r));
  }
});

test("loopback_server: refuses public 0.0.0.0 bind, injects security headers, serves JS, & proxies /api/health", async () => {
  assert.throws(() => startLoopbackAdminServer({ host: "0.0.0.0", port: 0, webDir: WEB_DIR }), /non-loopback/i);

  const { server: backendSrv, backendUrl } = await startMockBackendServer({ role: "admin" });
  const proxySrv = await startLoopbackAdminServer({
    host: "127.0.0.1",
    port: 0,
    backendUrl,
    webDir: WEB_DIR,
  });
  const proxyUrl = `http://127.0.0.1:${proxySrv.address().port}`;

  try {
    const entryRes = await fetch(`${proxyUrl}/`);
    assert.equal(entryRes.status, 200);
    assert.equal(entryRes.headers.get("x-content-type-options"), "nosniff");
    assert.equal(entryRes.headers.get("x-frame-options"), "DENY");
    assert.equal(entryRes.headers.get("referrer-policy"), "strict-origin-when-cross-origin");
    const html = await entryRes.text();
    assert.match(html, /id="app-root"/);

    const jsRes = await fetch(`${proxyUrl}/src/core/security.js`);
    assert.equal(jsRes.status, 200);
    assert.match(jsRes.headers.get("content-type") || "", /javascript/);

    const missingRes = await fetch(`${proxyUrl}/does-not-exist-anywhere.js`);
    assert.equal(missingRes.status, 404);

    const apiRes = await fetch(`${proxyUrl}/api/health`);
    assert.equal(apiRes.status, 200);
    const apiBody = await apiRes.json();
    assert.equal(apiBody.status, "ok");
    assert.ok(apiBody.proxied_xff);

    const cfgRes = await fetch(`${proxyUrl}/runtime-config.js`);
    assert.equal(cfgRes.status, 200);
    const cfgJs = await cfgRes.text();
    assert.match(cfgJs, /COMMENCYS_API_BASE = window\.location\.origin/);
    assert.match(cfgJs, /COMMENCYS_WS_BASE = `/);
    assert.ok(entryRes.headers.get("content-security-policy")?.includes("frame-ancestors 'none'"));

    const evilOriginRes = await fetch(`${proxyUrl}/api/health`, { headers: { Origin: "https://evil.example.org" } });
    assert.equal(evilOriginRes.status, 403);

    assert.throws(() => enforceBackendTransport("http://api.remote.example:8000"), /https:\/\//i);
    assert.equal(enforceBackendTransport("https://api.remote.example"), "https://api.remote.example");
    assert.equal(enforceBackendTransport("http://127.0.0.1:8000"), "http://127.0.0.1:8000");
    assert.equal(enforceBackendTransport("http://192.168.1.5:8000", true), "http://192.168.1.5:8000");
  } finally {
    await new Promise((r) => proxySrv.close(r));
    await new Promise((r) => backendSrv.close(r));
  }
});

test("CLI serve runs from external directory (os.tmpdir), serves installed package/, and proxies /api/health", async () => {
  const { server: backendSrv, backendUrl } = await startMockBackendServer({ role: "admin" });
  const tmpDataDir = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-cli-serve-"));
  const adminPw = process.env.SEED_ADMIN_PASSWORD || "J0sh_j*l3K_G4nt3ng";
  const child = spawn(
    process.execPath,
    [CLI_PATH, "serve", "--backend", backendUrl, "--port", "0", "--dir", tmpDataDir, "--username", "The-Chosen-One", "--password", adminPw],
    { cwd: os.tmpdir(), stdio: ["ignore", "pipe", "pipe"] }
  );
  try {
    const { port } = await new Promise((resolve, reject) => {
      let stdout = "";
      let stderr = "";
      const timer = setTimeout(() => reject(new Error(`serve timed out: stdout=${stdout} stderr=${stderr}`)), 5000);
      child.stdout.on("data", (chunk) => {
        stdout += chunk.toString("utf8");
        const m = stdout.match(/listening on http:\/\/127\.0\.0\.1:(\d+)\//i);
        if (m) { clearTimeout(timer); resolve({ port: Number(m[1]) }); }
      });
      child.stderr.on("data", (chunk) => { stderr += chunk.toString("utf8"); });
      child.on("exit", (code) => { clearTimeout(timer); reject(new Error(`serve exited ${code}: stderr=${stderr}`)); });
    });
    const baseUrl = `http://127.0.0.1:${port}`;
    const entry = await fetch(`${baseUrl}/`);
    assert.equal(entry.status, 200);
    assert.match(await entry.text(), /\/runtime-config\.js/);
    assert.equal((await fetch(`${baseUrl}/src/core/security.js`)).status, 200);
    assert.equal((await fetch(`${baseUrl}/api/health`)).status, 200);
    const cliMediaRes = await fetch(`${baseUrl}/api/media/cli-protected`);
    assert.equal(cliMediaRes.status, 200);
    assert.equal((await cliMediaRes.json()).via, "cli-vault");

    // Second boot `serve --dir tmpDataDir` WITHOUT credentials skips login & uses saved settings.backendUrl
    child.kill("SIGKILL");
    await new Promise((r) => child.once("close", r));
    const offlineChild = spawn(
      process.execPath,
      [CLI_PATH, "serve", "--port", "0", "--dir", tmpDataDir],
      { cwd: os.tmpdir(), stdio: ["ignore", "pipe", "pipe"] }
    );
    try {
      const offlinePort = await new Promise((resolve, reject) => {
        let out = "";
        let err = "";
        const t = setTimeout(() => reject(new Error(`offline serve timed out: stdout=${out} stderr=${err}`)), 5000);
        offlineChild.stdout.on("data", (c) => {
          out += c.toString("utf8");
          const m = out.match(/listening on http:\/\/127\.0\.0\.1:(\d+)\//i);
          if (m) { clearTimeout(t); resolve(Number(m[1])); }
        });
        offlineChild.stderr.on("data", (c) => { err += c.toString("utf8"); });
        offlineChild.on("exit", (code) => { clearTimeout(t); reject(new Error(`offline serve exited ${code}: stderr=${err}`)); });
      });
      assert.equal((await fetch(`http://127.0.0.1:${offlinePort}/api/health`)).status, 200);
    } finally {
      offlineChild.kill("SIGKILL");
      await new Promise((r) => offlineChild.once("close", r));
    }
  } finally {
    try { child.kill("SIGKILL"); } catch {}
    fs.rmSync(tmpDataDir, { recursive: true, force: true });
    backendSrv.closeAllConnections?.();
    await new Promise((r) => backendSrv.close(r));
  }
});
