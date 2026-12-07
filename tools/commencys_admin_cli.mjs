#!/usr/bin/env node
/** Commensys Distributable Admin Web CLI (Local Loopback Package). */

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import process from "node:process";
import { fileURLToPath } from "node:url";
import { decryptFlowsCredentials, encryptFlowsCredentials, hashPasswordScrypt, isLoopbackHost, readVaultAdminToken, verifyPasswordScrypt } from "./admin_cli/crypto_vault.mjs";
import { enforceBackendTransport, isJwtExpired } from "./admin_cli/backend_proxy.mjs";
import { startLoopbackAdminServer as startLoopbackServerBase } from "./admin_cli/loopback_server.mjs";
import { apiJson, authenticateAdminAndFetchBundle as fetchAndInstallBundle } from "./admin_cli/package_installer.mjs";
import { createLineReader, parseArgs, promptCredentials, promptHiddenTTY } from "./admin_cli/prompts.mjs";

const __filename = fileURLToPath(import.meta.url);
const REPO_ROOT = path.resolve(path.dirname(__filename), "..");
const DEFAULT_BACKEND = process.env.COMMENCYS_BACKEND_URL || "http://127.0.0.1:8000";
const DEFAULT_HOST = "127.0.0.1";
const DEFAULT_PORT = 1880;
const DEFAULT_DATA_DIR = process.env.COMMENCYS_ADMIN_DIR || path.join(os.homedir(), ".commencys-admin");

export { isLoopbackHost, hashPasswordScrypt, verifyPasswordScrypt, encryptFlowsCredentials, decryptFlowsCredentials, enforceBackendTransport, parseArgs, promptCredentials };

export function authenticateAdminAndFetchBundle(opts) {
  return fetchAndInstallBundle({ dataDir: DEFAULT_DATA_DIR, port: DEFAULT_PORT, host: DEFAULT_HOST, ...opts });
}

function readSavedBackendUrl(dataDir) {
  try {
    const raw = fs.readFileSync(path.join(dataDir, "settings.json"), "utf8");
    return JSON.parse(raw)?.backendUrl || "";
  } catch (err) {
    if (err?.code !== "ENOENT") console.warn(`[commencys-admin] Settings read skipped: ${err?.message || err}`);
    return "";
  }
}

function resolveDefaultWebDir(dataDir = DEFAULT_DATA_DIR) {
  const pkgDir = path.join(dataDir, "package");
  if (fs.existsSync(pkgDir)) return pkgDir;
  const repoWeb = path.join(REPO_ROOT, "web");
  if (fs.existsSync(path.join(repoWeb, "app.js"))) return repoWeb;
  throw new Error(`Admin package not installed in '${pkgDir}'. Run 'commencys-admin serve --backend https://<host>'.`);
}

export function startLoopbackAdminServer(opts = {}) {
  const dataDir = opts.dataDir || DEFAULT_DATA_DIR;
  const webDir = opts.webDir || resolveDefaultWebDir(dataDir);
  return startLoopbackServerBase({ webDir, dataDir, host: DEFAULT_HOST, port: DEFAULT_PORT, backendUrl: DEFAULT_BACKEND, ...opts });
}

function isInvokedAsCli() {
  if (!process.argv[1]) return false;
  try {
    return fs.realpathSync(process.argv[1]) === fs.realpathSync(__filename);
  } catch {
    return path.resolve(process.argv[1]) === __filename;
  }
}

async function runCli() {
  const { command, flags } = parseArgs(process.argv.slice(2));
  const dataDir = String(flags.dir || DEFAULT_DATA_DIR);
  const rawBackend = String(flags.backend || process.env.COMMENCYS_BACKEND_URL || readSavedBackendUrl(dataDir) || DEFAULT_BACKEND);
  const host = String(flags.host || DEFAULT_HOST);
  const port = flags.port !== undefined ? Number(flags.port) : DEFAULT_PORT;
  const allowNonLoopback = Boolean(flags["allow-non-loopback"]);
  const allowInsecureHttp = Boolean(flags["allow-insecure-http"]);

  if (command === "hash-pw") {
    const reader = !process.stdin.isTTY ? createLineReader() : null;
    try {
      const pw = flags.password ? String(flags.password) : process.stdin.isTTY ? await promptHiddenTTY("Password: ") : (await reader.readLine()).trimEnd();
      console.log(hashPasswordScrypt(pw));
    } finally {
      if (reader) reader.close();
    }
    return;
  }

  if (command === "help" || flags.help || process.argv.includes("-h")) {
    console.log([
      "Commensys Admin Web CLI (@commensys/admin-cli)",
      "Usage: commencys-admin <command> --backend <URL> [--port 1880] [--dir PATH]",
      "Commands:",
      "  install   Authenticate admin + JIT token, verify SHA-256 package, write local vault",
      "  serve     Authenticate, refresh verified package, and bind local loopback UI",
      "  status    Print backend admin security telemetry",
      "  graph     Print live system topology graph JSON",
      "  audit     Query audit logs (--q, --limit)",
      "  hash-pw   Generate scrypt password hash",
    ].join("\n"));
    return;
  }

  if (!allowNonLoopback && !isLoopbackHost(host)) {
    throw new Error(`Security policy violation: Admin Web cannot bind to '${host}'. Use 127.0.0.1.`);
  }
  const backendUrl = enforceBackendTransport(rawBackend, allowInsecureHttp);

  const localPkgDir = path.join(dataDir, "package");
  const hasLocalInstall = fs.existsSync(path.join(dataDir, "settings.json")) && fs.existsSync(path.join(localPkgDir, "app.js"));
  const cachedToken = hasLocalInstall ? readVaultAdminToken(dataDir) : "";
  const hasValidVaultToken = Boolean(cachedToken) && !isJwtExpired(cachedToken);
  const hasExplicitCreds = Boolean(flags.username || flags.password || process.env.COMMENCYS_ADMIN_USERNAME || process.env.COMMENCYS_ADMIN_PASSWORD);
  if ((command === "serve" || command === "start") && hasLocalInstall && !flags.reinstall && hasValidVaultToken && !hasExplicitCreds) {
    const server = await startLoopbackAdminServer({ host, port, backendUrl, allowNonLoopback, webDir: localPkgDir, dataDir });
    const boundPort = server.address()?.port ?? port;
    console.log(`Commensys Admin Web listening on http://${host}:${boundPort}/ (backend: ${backendUrl}, package: ${localPkgDir})`);
    return;
  }

  const creds = await promptCredentials(flags);

  if (["install", "setup", "serve", "start"].includes(command)) {
    const expectedBundleSha256 = String(flags["expected-bundle-sha256"] || process.env.COMMENCYS_BUNDLE_SHA256 || "").trim();
    const installed = await authenticateAdminAndFetchBundle({
      backendUrl,
      username: creds.username,
      password: creds.password,
      dataDir,
      port,
      host,
      expectedBundleSha256,
    });
    console.log(JSON.stringify({ status: "installed", package: installed.manifest.package_name, version: installed.manifest.version, bundle_sha256: installed.bundleSha256, uiHost: host, uiPort: port, backendUrl, dataDir: installed.dataDir }));
    if (command === "serve" || command === "start") {
      const packageWebDir = path.join(installed.dataDir, "package");
      const server = await startLoopbackAdminServer({ host, port, backendUrl, allowNonLoopback, webDir: packageWebDir, dataDir: installed.dataDir, cliBearerToken: installed.login.access_token });
      const boundPort = server.address()?.port ?? port;
      console.log(`Commensys Admin Web listening on http://${host}:${boundPort}/ (backend: ${backendUrl}, package: ${packageWebDir})`);
    }
    return;
  }

  const login = await apiJson(backendUrl, "/api/auth/login", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ username_or_email: creds.username, password: creds.password }) });
  if (login?.user?.role !== "admin") throw new Error("Admin role required.");

  if (command === "status") {
    console.log(JSON.stringify(await apiJson(backendUrl, "/api/admin/security/status", { headers: { Authorization: `Bearer ${login.access_token}` } }), null, 2));
    return;
  }
  if (command === "graph") {
    console.log(JSON.stringify(await apiJson(backendUrl, "/api/admin/graph", { headers: { Authorization: `Bearer ${login.access_token}` } }), null, 2));
    return;
  }
  if (command === "audit") {
    const q = flags.q ? `q=${encodeURIComponent(String(flags.q))}&` : "";
    console.log(JSON.stringify(await apiJson(backendUrl, `/api/audit/query?${q}limit=${Number(flags.limit || 25)}`, { headers: { Authorization: `Bearer ${login.access_token}` } }), null, 2));
    return;
  }
  throw new Error(`Unknown command '${command}'. Run with --help for usage.`);
}

if (isInvokedAsCli()) {
  runCli().catch((err) => { console.error(`[commencys-admin] ${err.message}`); process.exit(1); });
}
