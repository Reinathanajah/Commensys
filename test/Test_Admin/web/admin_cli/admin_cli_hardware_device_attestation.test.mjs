import assert from "node:assert/strict";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

import { startLoopbackAdminServer } from "../../../../tools/commencys_admin_cli.mjs";
import { deriveDeviceId, loadOrCreateDeviceIdentity } from "../../../../tools/admin_cli/hardware_bridge.mjs";
import { clearDeviceRegistrationCache } from "../../../../tools/admin_cli/device_registrar.mjs";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, "../../../..");
const WEB_DIR = path.join(REPO_ROOT, "web");

test("hardware_bridge: derives deterministic AD<hex> ID without leaking hostname & binds Ed25519 key to AES-GCM vault", () => {
  const idA = deriveDeviceId("uuid-1", "DESKTOP-N2FHGAS", "win32", "x64");
  const idB = deriveDeviceId("uuid-1", "DESKTOP-N2FHGAS", "win32", "x64");
  const idC = deriveDeviceId("uuid-2", "DESKTOP-OTHER01", "win32", "x64");
  assert.match(idA, /^AD[0-9A-F]{10}$/);
  assert.equal(idA, idB);
  assert.notEqual(idA, idC);
  assert.equal(idA.includes("N2FHGAS"), false);

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-hw-id-"));
  try {
    const dev1 = loadOrCreateDeviceIdentity(tmpDir, "secret-123");
    const dev2 = loadOrCreateDeviceIdentity(tmpDir, "secret-123");
    assert.match(dev1.deviceId, /^AD[0-9A-F]{10}$/);
    assert.equal(dev1.deviceId, dev2.deviceId);
    assert.equal(dev1.publicKeySpki, dev2.publicKeySpki);

    const encPath = path.join(tmpDir, "device_identity.enc.json");
    assert.equal(fs.existsSync(encPath), true);
    const rawVault = fs.readFileSync(encPath, "utf8");
    assert.equal(rawVault.includes(os.hostname()), false);
    assert.equal(rawVault.includes("BEGIN PRIVATE KEY"), false);

    // Mismatched secret cannot decrypt sealed Ed25519 private key and rotates safely instead of reusing leaked key
    const rotated = loadOrCreateDeviceIdentity(tmpDir, "wrong-secret");
    assert.notEqual(rotated.publicKeySpki, dev1.publicKeySpki);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test("loopback_server + backend_proxy: auto-registers Ed25519 device, signs CRUD calls, & blocks cross-site probes", async () => {
  clearDeviceRegistrationCache();
  const regRecords = [];
  const proxiedCrudCalls = [];

  const mockBackend = http.createServer(async (req, res) => {
    const u = new URL(req.url || "/", "http://127.0.0.1");
    const chunks = [];
    for await (const c of req) chunks.push(c);
    const rawBody = Buffer.concat(chunks).toString("utf8");
    const jsonBody = rawBody ? JSON.parse(rawBody) : {};

    res.setHeader("Content-Type", "application/json");
    if (u.pathname === "/api/admin/devices/register" && req.method === "POST") {
      regRecords.push({ auth: req.headers.authorization, body: jsonBody });
      res.end(JSON.stringify({ device_id: jsonBody.device_id, revoked: false }));
      return;
    }
    if (u.pathname === "/api/incidents/INC-9/status" && req.method === "POST") {
      proxiedCrudCalls.push({ path: `${u.pathname}${u.search}`, method: req.method, headers: req.headers });
      res.end(JSON.stringify({ id: "INC-9", status: jsonBody.status || "broadcast" }));
      return;
    }
    res.statusCode = 404;
    res.end(JSON.stringify({ detail: "Not found" }));
  });

  await new Promise((r) => mockBackend.listen(0, "127.0.0.1", r));
  const backendUrl = `http://127.0.0.1:${mockBackend.address().port}`;
  const tmpData = fs.mkdtempSync(path.join(os.tmpdir(), "commensys-cli-dev-"));
  fs.writeFileSync(path.join(tmpData, "settings.json"), JSON.stringify({ credentialSecret: "unit-sec-42" }));

  const proxySrv = await startLoopbackAdminServer({
    host: "127.0.0.1",
    port: 0,
    backendUrl,
    webDir: WEB_DIR,
    dataDir: tmpData,
    cliBearerToken: "tok-admin-unit",
  });
  const proxyUrl = `http://127.0.0.1:${proxySrv.address().port}`;

  try {
    // 1. Cross-site Fetch Metadata probes to loopback CLI must be denied 403
    const crossProbe = await fetch(`${proxyUrl}/runtime-config.js`, { headers: { "Sec-Fetch-Site": "cross-site", "Sec-Fetch-Mode": "cors" } });
    assert.equal(crossProbe.status, 403);

    // 2. runtime-config.js exposes only the irreversible AD<hex> device ID
    const cfgRes = await fetch(`${proxyUrl}/runtime-config.js`, { headers: { "Sec-Fetch-Site": "same-origin" } });
    assert.equal(cfgRes.status, 200);
    const cfgTxt = await cfgRes.text();
    const idMatch = cfgTxt.match(/COMMENCYS_ADMIN_DEVICE_ID = "(AD[0-9A-F]{10})"/);
    assert.ok(idMatch?.[1], "Expected AD<hex> device ID in runtime-config.js");
    const expectedDevId = idMatch[1];

    // 3. Even if a browser attempts to spoof X-Admin-Device-Id, CLI proxy strips & replaces with real Ed25519 signature
    const crudRes = await fetch(`${proxyUrl}/api/incidents/INC-9/status`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Admin-Device-Id": "ADDEADBEEF00",
        "X-Admin-Device-Sig": "forged",
      },
      body: JSON.stringify({ status: "resolved" }),
    });
    assert.equal(crudRes.status, 200);
    assert.ok(regRecords.length >= 1);
    assert.equal(regRecords[0].body.device_id, expectedDevId);
    assert.equal(proxiedCrudCalls.length, 1);

    const hdrs = proxiedCrudCalls[0].headers;
    assert.equal(hdrs["x-admin-device-id"], expectedDevId);
    const spkiBuf = Buffer.from(regRecords[0].body.public_key_spki, "base64url");
    const pubKey = crypto.createPublicKey({ key: spkiBuf, format: "der", type: "spki" });
    const msg = `COMMENSYS-DEV-V1\nPOST\n/api/incidents/INC-9/status\n${hdrs["x-admin-device-ts"]}\n${hdrs["x-admin-device-nonce"]}\n${expectedDevId}`;
    const validSig = crypto.verify(null, Buffer.from(msg, "utf8"), pubKey, Buffer.from(hdrs["x-admin-device-sig"], "base64url"));
    assert.equal(validSig, true, "Ed25519 signature forwarded by Admin CLI proxy must verify cleanly");
  } finally {
    proxySrv.closeAllConnections?.();
    await new Promise((r) => proxySrv.close(r));
    mockBackend.closeAllConnections?.();
    await new Promise((r) => mockBackend.close(r));
    fs.rmSync(tmpData, { recursive: true, force: true });
  }
});
