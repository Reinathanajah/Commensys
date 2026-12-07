import crypto from "node:crypto";
import { loadOrCreateDeviceIdentity } from "./hardware_bridge.mjs";

const _REGISTERED_SESSIONS = new Map();

export async function prepareAndRegisterDevice({ backendUrl, accessToken, dataDir = "", credentialSecret = "" }) {
  const identity = loadOrCreateDeviceIdentity(dataDir, credentialSecret);
  if (accessToken && backendUrl) {
    try {
      await registerDeviceWithBackend(backendUrl, accessToken, identity);
    } catch (err) {
      // Non-fatal if target server is offline or running legacy endpoints; proxy will retry on demand.
      console.warn?.(`[device-registrar] Deferred registration: ${err?.message || err}`);
    }
  }
  return identity;
}

export async function registerDeviceWithBackend(backendUrl, authHeaderOrToken, deviceIdentity) {
  if (!deviceIdentity?.deviceId || !deviceIdentity?.publicKeySpki) return null;
  const authValue = String(authHeaderOrToken || "").trim();
  if (!authValue) return null;
  const header = authValue.toLowerCase().startsWith("bearer ") ? authValue : `Bearer ${authValue}`;
  const target = `${backendUrl.replace(/\/$/, "")}/api/admin/devices/register`;
  const res = await fetch(target, {
    method: "POST",
    redirect: "manual",
    signal: AbortSignal.timeout(15_000),
    headers: { "Content-Type": "application/json", Authorization: header },
    body: JSON.stringify({
      device_id: deviceIdentity.deviceId,
      public_key_spki: deviceIdentity.publicKeySpki,
      platform: deviceIdentity.platform || "",
      arch: deviceIdentity.arch || "",
    }),
  });
  if (!res.ok) {
    const errBody = await res.json().catch(() => ({}));
    const err = new Error(errBody?.detail || `Device registration HTTP ${res.status}`);
    err.status = res.status;
    throw err;
  }
  const cacheKey = crypto.createHash("sha256").update(`${backendUrl}|${deviceIdentity.deviceId}|${deviceIdentity.publicKeySpki}|${header}`).digest("hex");
  _REGISTERED_SESSIONS.set(cacheKey, Date.now());
  return res.json();
}

export async function ensureDeviceRegisteredForProxy(backendUrl, authHeader, deviceIdentity, pathname) {
  if (!deviceIdentity || !authHeader || pathname === "/api/admin/devices/register" || pathname.startsWith("/api/auth/login") || pathname.startsWith("/api/auth/csrf")) {
    return false;
  }
  const cacheKey = crypto.createHash("sha256").update(`${backendUrl}|${deviceIdentity.deviceId}|${deviceIdentity.publicKeySpki}|${authHeader}`).digest("hex");
  if (_REGISTERED_SESSIONS.has(cacheKey)) return true;
  try {
    await registerDeviceWithBackend(backendUrl, authHeader, deviceIdentity);
    return true;
  } catch (err) {
    console.warn?.(`[device-registrar] Proxy registration retry deferred: ${err?.message || err}`);
    return false;
  }
}

export function clearDeviceRegistrationCache() {
  _REGISTERED_SESSIONS.clear();
}
