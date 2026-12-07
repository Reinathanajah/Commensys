import { execFileSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { decryptFlowsCredentials, encryptFlowsCredentials } from "./crypto_vault.mjs";

const _EXEC_OPTS = { shell: false, windowsHide: true, timeout: 4000, encoding: "utf8" };
let _cachedRawHwUuid = "";

function _readHardwareUuidZeroShell() {
  const plat = os.platform();
  if (plat === "win32") {
    try {
      const regExe = path.join(process.env.SystemRoot || "C:\\Windows", "System32", "reg.exe");
      const key = ["HKLM", "SOFTWARE", "Microsoft", "Cryptography"].join("\\");
      const out = execFileSync(regExe, ["query", key, "/v", "MachineGuid"], _EXEC_OPTS);
      const match = String(out || "").match(/MachineGuid\s+REG_SZ\s+([A-Za-z0-9-]+)/i);
      if (match?.[1]) return match[1].trim().toLowerCase();
    } catch { /* Sandbox fallback below */ }
  } else if (plat === "darwin") {
    try {
      const out = execFileSync("/usr/sbin/ioreg", ["-rd1", "-c", "IOPlatformExpertDevice"], _EXEC_OPTS);
      const match = String(out || "").match(/"IOPlatformUUID"\s*=\s*"([^"]+)"/i);
      if (match?.[1]) return match[1].trim().toLowerCase();
    } catch { /* Sandbox fallback below */ }
  } else {
    for (const p of ["/sys/class/dmi/id/product_uuid", "/etc/machine-id", "/var/lib/dbus/machine-id"]) {
      try {
        const val = fs.readFileSync(p, "utf8").trim().toLowerCase();
        if (val) return val;
      } catch { /* Continue candidate chain */ }
    }
  }
  return "";
}

function _fallbackHardwareMaterial() {
  const cpus = os.cpus?.() || [];
  const nics = os.networkInterfaces?.() || {};
  const macs = Object.values(nics).flat().filter((n) => n && !n.internal && n.mac && n.mac !== "00:00:00:00:00:00").map((n) => n.mac).sort();
  return `${cpus[0]?.model || "cpu"}|${macs.slice(0, 2).join(",")}|${os.userInfo?.()?.username || ""}`;
}

export function deriveDeviceId(hwUuid, hostname, platform = os.platform(), arch = os.arch()) {
  const seed = `commensys:admin-device:v1|${String(hwUuid || "").trim().toLowerCase()}|${String(hostname || "").trim().toUpperCase()}|${platform}|${arch}`;
  return `AD${crypto.createHash("sha256").update(seed).digest("hex").slice(0, 10).toUpperCase()}`;
}

function _buildSigningApi(deviceId, publicKeySpki, privateKeyPem, platform, arch) {
  const privKey = crypto.createPrivateKey(privateKeyPem);
  return {
    deviceId,
    publicKeySpki,
    platform,
    arch,
    signRequest(method, pathQuery) {
      const ts = String(Date.now());
      const nonce = crypto.randomBytes(16).toString("hex");
      const msg = `COMMENSYS-DEV-V1\n${String(method || "GET").toUpperCase()}\n${pathQuery}\n${ts}\n${nonce}\n${deviceId}`;
      const sig = crypto.sign(null, Buffer.from(msg, "utf8"), privKey).toString("base64url");
      return {
        "x-admin-device-id": deviceId,
        "x-admin-device-ts": ts,
        "x-admin-device-nonce": nonce,
        "x-admin-device-sig": sig,
      };
    },
    rotateSignature(nextSpki) {
      const msg = `COMMENSYS-KEY-ROTATE\n${deviceId}\n${nextSpki}`;
      return crypto.sign(null, Buffer.from(msg, "utf8"), privKey).toString("base64url");
    },
  };
}

export function loadOrCreateDeviceIdentity(dataDir = "", credentialSecret = "") {
  const plat = os.platform();
  const arch = os.arch();
  const hostname = String(os.hostname() || "").trim().toUpperCase();
  if (!_cachedRawHwUuid) {
    _cachedRawHwUuid = _readHardwareUuidZeroShell() || _fallbackHardwareMaterial();
  }
  const rawHwUuid = _cachedRawHwUuid;
  const deviceId = deriveDeviceId(rawHwUuid, hostname, plat, arch);
  const sealSecret = `${credentialSecret || "local-ephemeral"}|${rawHwUuid}|${hostname}`;
  const identityPath = dataDir ? path.join(dataDir, "device_identity.enc.json") : "";

  if (identityPath && fs.existsSync(identityPath)) {
    try {
      const enc = JSON.parse(fs.readFileSync(identityPath, "utf8"));
      const parsed = decryptFlowsCredentials(enc, sealSecret);
      if (parsed?.deviceId === deviceId && parsed?.publicKeySpki && parsed?.privateKeyPem) {
        return _buildSigningApi(deviceId, parsed.publicKeySpki, parsed.privateKeyPem, plat, arch);
      }
    } catch { /* Regenerate when sealed identity cannot unwrap cleanly */ }
  }

  const { publicKey, privateKey } = crypto.generateKeyPairSync("ed25519");
  const publicKeySpki = publicKey.export({ format: "der", type: "spki" }).toString("base64url");
  const privateKeyPem = privateKey.export({ format: "pem", type: "pkcs8" }).toString();

  if (dataDir) {
    try {
      fs.mkdirSync(dataDir, { recursive: true });
      const sealed = encryptFlowsCredentials({ deviceId, publicKeySpki, privateKeyPem, createdAt: new Date().toISOString() }, sealSecret);
      fs.writeFileSync(identityPath, JSON.stringify(sealed, null, 2), "utf8");
      try { fs.chmodSync(identityPath, 0o600); } catch { /* Windows NTFS ignores POSIX mode */ }
    } catch { /* Ephemeral memory identity remains valid even on read-only paths */ }
  }

  return _buildSigningApi(deviceId, publicKeySpki, privateKeyPem, plat, arch);
}
