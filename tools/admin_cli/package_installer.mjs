import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { decryptFlowsCredentials, encryptFlowsCredentials, hashPasswordScrypt, readVaultCredentialSecret } from "./crypto_vault.mjs";
import { prepareAndRegisterDevice } from "./device_registrar.mjs";

const FORBIDDEN_BUNDLE_EXTS = new Set([
  ".exe", ".bat", ".cmd", ".ps1", ".sh", ".dll", ".so", ".dylib",
  ".mjs", ".cjs", ".py", ".php", ".vbs", ".scr", ".msi", ".com", ".jar",
]);

export async function apiJson(backendUrl, route, options = {}) {
  const url = `${backendUrl.replace(/\/$/, "")}${route}`;
  const res = await fetch(url, { redirect: "manual", signal: AbortSignal.timeout(25_000), ...options });
  if (res.status >= 300 && res.status < 400) {
    throw new Error(`Security policy: unexpected HTTP ${res.status} redirect on ${route} blocked.`);
  }
  const text = await res.text();
  let data = null;
  try {
    data = text ? JSON.parse(text) : {};
  } catch (err) {
    /* Non-JSON HTTP body fallback preserved for raw diagnostics */
    data = { raw: text, parseError: err?.message };
  }
  if (!res.ok) {
    const err = new Error(data?.detail || `HTTP ${res.status} on ${route}`);
    err.status = res.status;
    err.data = data;
    throw err;
  }
  return data;
}

function writeSecretFile(filePath, content) {
  fs.writeFileSync(filePath, content, { encoding: "utf8", mode: 0o600 });
  try {
    fs.chmodSync(filePath, 0o600);
  } catch (err) {
    if (process.platform !== "win32") console.warn?.(`[package-installer] chmod 0600 skipped: ${err?.message || err}`);
  }
}

function ensurePrivateDir(dirPath) {
  fs.mkdirSync(dirPath, { recursive: true, mode: 0o700 });
  try {
    fs.chmodSync(dirPath, 0o700);
  } catch (err) {
    if (process.platform !== "win32") console.warn?.(`[package-installer] chmod 0700 skipped: ${err?.message || err}`);
  }
}

function verifyBundleHmacSignature(manifest, bundle) {
  if (!manifest.hmac_signature && !bundle.hmac_signature) return;
  const mSig = String(manifest.hmac_signature || "");
  const bSig = String(bundle.hmac_signature || "");
  const validHex = /^[0-9a-f]{64}$/i.test(mSig) && /^[0-9a-f]{64}$/i.test(bSig);
  if (!validHex || !crypto.timingSafeEqual(Buffer.from(mSig, "hex"), Buffer.from(bSig, "hex"))) {
    throw new Error("Admin package integrity mismatch (HMAC signature verification failed).");
  }
}

function validateAndDecodeBundleFiles(fileEntries, expectedBundleSha256, manifest, bundle) {
  const canonicalParts = [];
  const decodedFiles = [];
  for (const item of fileEntries) {
    const rel = String(item.path || "").replace(/^[/\\]+/, "");
    const ext = path.extname(rel).toLowerCase();
    if (!rel || rel.includes("\0") || rel.includes("..") || /^[a-zA-Z]:/.test(rel) || FORBIDDEN_BUNDLE_EXTS.has(ext)) {
      throw new Error(`Unsafe package entry path or extension rejected: ${rel}`);
    }
    const rawBuf = Buffer.from(String(item.content_base64 || ""), "base64");
    const fileSha = crypto.createHash("sha256").update(rawBuf).digest("hex");
    if (item.sha256 && item.sha256 !== fileSha) {
      throw new Error(`Integrity mismatch for packaged file '${item.path}'.`);
    }
    canonicalParts.push(`${item.path}:${fileSha}`);
    decodedFiles.push({ rel, rawBuf });
  }
  const computedSha = crypto.createHash("sha256").update(canonicalParts.join("|")).digest("hex");
  if (bundle.bundle_sha256 !== computedSha || manifest.bundle_sha256 !== computedSha) {
    throw new Error("Admin package integrity mismatch (SHA-256 verification failed).");
  }
  const pinnedSha = String(expectedBundleSha256 || "").trim().toLowerCase();
  if (pinnedSha && pinnedSha !== computedSha) {
    throw new Error(`Airgap bundle SHA-256 pin mismatch: expected ${pinnedSha}, got ${computedSha}.`);
  }
  verifyBundleHmacSignature(manifest, bundle);
  return { computedSha, decodedFiles };
}

export async function authenticateAdminAndFetchBundle({
  backendUrl,
  username,
  password,
  dataDir,
  port = 1880,
  host = "127.0.0.1",
  credentialSecret = "",
  expectedBundleSha256 = "",
}) {
  const effectiveSecret = String(credentialSecret || readVaultCredentialSecret(dataDir) || crypto.randomBytes(32).toString("hex"));
  const login = await apiJson(backendUrl, "/api/auth/login", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ username_or_email: username, password }),
  });
  if (!login?.access_token || login?.user?.role !== "admin") {
    throw new Error(`Access denied: account '${username}' has role '${login?.user?.role || "unknown"}'; 'admin' role required.`);
  }
  const jit = await apiJson(backendUrl, "/api/auth/jit", {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${login.access_token}` },
    body: JSON.stringify({ password }),
  });
  const manifest = await apiJson(backendUrl, "/api/admin/package/manifest", {
    method: "GET",
    headers: { Authorization: `Bearer ${login.access_token}` },
  });
  const bundle = await apiJson(backendUrl, "/api/admin/package/bundle", {
    method: "GET",
    headers: { Authorization: `Bearer ${login.access_token}`, "X-JIT-Token": jit.jit_token },
  });

  const fileEntries = Array.isArray(bundle.files) ? bundle.files : [];
  if (fileEntries.length === 0) {
    throw new Error("Admin package bundle is empty or missing required files.");
  }
  const { computedSha, decodedFiles } = validateAndDecodeBundleFiles(fileEntries, expectedBundleSha256, manifest, bundle);

  ensurePrivateDir(dataDir);
  const filesDir = path.resolve(dataDir, "package");
  const stagingDir = path.resolve(dataDir, `package.staging.${process.pid}`);
  fs.rmSync(stagingDir, { recursive: true, force: true });
  fs.mkdirSync(stagingDir, { recursive: true });
  try {
    for (const { rel, rawBuf } of decodedFiles) {
      const targetPath = path.resolve(stagingDir, rel);
      if (!targetPath.startsWith(stagingDir + path.sep) && targetPath !== stagingDir) {
        throw new Error(`Unsafe package entry path rejected: ${rel}`);
      }
      fs.mkdirSync(path.dirname(targetPath), { recursive: true });
      fs.writeFileSync(targetPath, rawBuf);
    }
    fs.rmSync(filesDir, { recursive: true, force: true });
    fs.renameSync(stagingDir, filesDir);
  } catch (err) {
    fs.rmSync(stagingDir, { recursive: true, force: true });
    throw err;
  }

  const settingsObj = {
    backendUrl,
    uiHost: host,
    uiPort: Number(port),
    adminAuth: { type: "credentials", users: [{ username, password: hashPasswordScrypt(password), permissions: "*" }] },
    credentialSecret: effectiveSecret,
    httpNodeAuth: { roleRequired: "admin", loopbackOnly: true },
    packageName: bundle.package_name || manifest.package_name,
    packageVersion: bundle.version || manifest.version,
    bundleSha256: computedSha,
    installedAt: new Date().toISOString(),
  };
  const flowsObj = bundle.default_flows || { schema: "commensys-nodered-flows-v1", nodes: [] };
  const flowsCredObj = encryptFlowsCredentials(
    {
      layaBaseUrl: flowsObj?.policy?.laya_base_url || "http://127.0.0.1:8000",
      adminUser: username,
      adminAccessToken: login.access_token,
      bundleSha256: computedSha,
      issuedAt: new Date().toISOString(),
    },
    effectiveSecret
  );

  const settingsPath = path.join(dataDir, "settings.json");
  const flowsPath = path.join(dataDir, "flows.json");
  const flowsCredPath = path.join(dataDir, "flows_cred.json");
  writeSecretFile(settingsPath, JSON.stringify(settingsObj, null, 2));
  writeSecretFile(flowsPath, JSON.stringify(flowsObj, null, 2));
  writeSecretFile(flowsCredPath, JSON.stringify(flowsCredObj, null, 2));
  const deviceIdentity = await prepareAndRegisterDevice({ backendUrl, accessToken: login.access_token, dataDir, credentialSecret: effectiveSecret });
  return { login, manifest, bundleSha256: computedSha, deviceId: deviceIdentity.deviceId, dataDir, settingsPath, flowsPath, flowsCredPath };
}
