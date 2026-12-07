import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";

const IPV4_LOOPBACK_RE = /^127\.(?:25[0-5]|2[0-4]\d|1?\d?\d)\.(?:25[0-5]|2[0-4]\d|1?\d?\d)\.(?:25[0-5]|2[0-4]\d|1?\d?\d)$/;

export function isLoopbackHost(host) {
  const normalized = String(host || "").trim().toLowerCase().replace(/^\[|\]$/g, "");
  if (!normalized) return false;
  return normalized === "localhost" || normalized === "::1" || IPV4_LOOPBACK_RE.test(normalized);
}

export function hashPasswordScrypt(password, saltHex = crypto.randomBytes(16).toString("hex")) {
  const derived = crypto.scryptSync(String(password), saltHex, 32).toString("hex");
  return `scrypt$${saltHex}$${derived}`;
}

export function verifyPasswordScrypt(password, storedHash) {
  const parts = String(storedHash || "").split("$");
  if (parts.length !== 3 || parts[0] !== "scrypt") return false;
  const [, saltHex, expectedHex] = parts;
  const derived = crypto.scryptSync(String(password), saltHex, 32);
  const expected = Buffer.from(expectedHex, "hex");
  if (derived.length !== expected.length) return false;
  return crypto.timingSafeEqual(derived, expected);
}

const CRED_AAD = Buffer.from("commencys-nodered-cred-v1", "utf8");

export function encryptFlowsCredentials(payloadObj, credentialSecret) {
  if (!credentialSecret) throw new Error("credentialSecret must not be empty.");
  const key = crypto.createHash("sha256").update(String(credentialSecret)).digest();
  const nonce = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv("aes-256-gcm", key, nonce);
  cipher.setAAD(CRED_AAD);
  const plaintext = JSON.stringify(payloadObj);
  const ciphertext = Buffer.concat([cipher.update(plaintext, "utf8"), cipher.final()]);
  const tag = cipher.getAuthTag();
  return {
    alg: "aes-256-gcm",
    v: 1,
    $: `${nonce.toString("hex")}:${ciphertext.toString("hex")}:${tag.toString("hex")}`,
  };
}

export function decryptFlowsCredentials(encryptedObj, credentialSecret) {
  if (!credentialSecret) throw new Error("credentialSecret must not be empty.");
  const encoded = String(encryptedObj?.$ || "");
  const parts = encoded.split(":");
  if (parts.length !== 3) {
    throw new Error("Invalid encrypted flows_cred payload format");
  }
  const [nonceHex, dataHex, tagHex] = parts;
  const key = crypto.createHash("sha256").update(String(credentialSecret)).digest();
  const decipher = crypto.createDecipheriv("aes-256-gcm", key, Buffer.from(nonceHex, "hex"));
  decipher.setAAD(CRED_AAD);
  decipher.setAuthTag(Buffer.from(tagHex, "hex"));
  const plain = Buffer.concat([
    decipher.update(Buffer.from(dataHex, "hex")),
    decipher.final(),
  ]).toString("utf8");
  return JSON.parse(plain);
}

export function readVaultAdminToken(dataDir) {
  if (!dataDir) return "";
  try {
    const settings = JSON.parse(fs.readFileSync(path.join(dataDir, "settings.json"), "utf8"));
    const flowsCred = JSON.parse(fs.readFileSync(path.join(dataDir, "flows_cred.json"), "utf8"));
    const creds = decryptFlowsCredentials(flowsCred, settings?.credentialSecret);
    return typeof creds?.adminAccessToken === "string" ? creds.adminAccessToken : "";
  } catch (err) {
    if (err?.code !== "ENOENT") console.warn(`[crypto-vault] Token read skipped: ${err?.message || err}`);
    return "";
  }
}

export function readVaultCredentialSecret(dataDir) {
  if (!dataDir) return "";
  try {
    const settings = JSON.parse(fs.readFileSync(path.join(dataDir, "settings.json"), "utf8"));
    return typeof settings?.credentialSecret === "string" ? settings.credentialSecret : "";
  } catch (err) {
    if (err?.code !== "ENOENT") console.warn(`[crypto-vault] Secret read skipped: ${err?.message || err}`);
    return "";
  }
}
