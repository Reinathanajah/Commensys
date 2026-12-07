#!/usr/bin/env node
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";

function parseArgs(argv) {
  const opts = {
    apk: path.resolve("build/app/outputs/flutter-apk/app-release.apk"),
    backend: "https://api.commensys.my.id",
    install: false,
    serial: "",
    sdkRoot: process.env.ANDROID_SDK_ROOT || process.env.ANDROID_HOME || "",
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--apk" && argv[i + 1]) opts.apk = path.resolve(argv[++i]);
    else if (arg === "--backend" && argv[i + 1]) opts.backend = argv[++i];
    else if (arg === "--serial" && argv[i + 1]) opts.serial = argv[++i];
    else if (arg === "--sdk" && argv[i + 1]) opts.sdkRoot = argv[++i];
    else if (arg === "--install") opts.install = true;
  }
  return opts;
}

function findTool(sdkRoot, relCandidates) {
  for (const rel of relCandidates) {
    const full = path.join(sdkRoot, rel);
    if (fs.existsSync(full)) return full;
  }
  return null;
}

function findApksigner(sdkRoot) {
  const btDir = path.join(sdkRoot, "build-tools");
  if (!fs.existsSync(btDir)) return null;
  const versions = fs.readdirSync(btDir).sort().reverse();
  const ext = process.platform === "win32" ? ".bat" : "";
  for (const ver of versions) {
    const candidate = path.join(btDir, ver, `apksigner${ext}`);
    if (fs.existsSync(candidate)) return candidate;
  }
  return null;
}

function computeHashes(filePath) {
  const buf = fs.readFileSync(filePath);
  return {
    bytes: buf.length,
    mb: Number((buf.length / (1024 * 1024)).toFixed(2)),
    sha256: crypto.createHash("sha256").update(buf).digest("hex"),
    sha512: crypto.createHash("sha512").update(buf).digest("hex"),
  };
}

function runCommand(cmd, args, opts = {}) {
  const isWinBat = process.platform === "win32" && /\.(bat|cmd)$/i.test(cmd);
  if (isWinBat) {
    return execFileSync("cmd.exe", ["/c", cmd, ...args], {
      encoding: "utf-8",
      stdio: ["ignore", "pipe", "pipe"],
      ...opts,
    });
  }
  return execFileSync(cmd, args, {
    encoding: "utf-8",
    stdio: ["ignore", "pipe", "pipe"],
    ...opts,
  });
}

function inspectApkZipEntries(apkPath) {
  const out = runCommand("python", [
    "-B",
    "-c",
    [
      "import json, sys, zipfile",
      "with zipfile.ZipFile(sys.argv[1]) as z:",
      "    names = z.namelist()",
      "abis = sorted({n.split('/')[1] for n in names if n.startswith('lib/') and n.endswith('/libapp.so')})",
      "print(json.dumps({'abis': abis, 'has_manifest': 'AndroidManifest.xml' in names, 'entries': len(names)}))",
    ].join("\n"),
    apkPath,
  ]);
  return JSON.parse(out.trim());
}

function verifySignature(apksigner, apkPath) {
  const output = runCommand(apksigner, ["verify", "--verbose", "--print-certs", apkPath]);
  const lines = output.split(/\r?\n/).map((l) => l.trim()).filter(Boolean);
  const schemes = {};
  const certs = {};
  for (const line of lines) {
    const mScheme = /^Verified using (v\d+ scheme.*): (true|false)$/i.exec(line);
    if (mScheme) schemes[mScheme[1]] = mScheme[2] === "true";
    const mCert = /^Signer #1 certificate (DN|SHA-256 digest|SHA-1 digest|MD5 digest): (.+)$/i.exec(line);
    if (mCert) certs[mCert[1]] = mCert[2];
    const mKey = /^Signer #1 key (algorithm|size \(bits\)|public key SHA-256 digest): (.+)$/i.exec(line);
    if (mKey) certs[`key_${mKey[1]}`] = mKey[2];
  }
  return { verified: lines.some((l) => l === "Verifies"), schemes, certs };
}

function adbArgs(serial, args) {
  return serial ? ["-s", serial, ...args] : args;
}

function installAndLaunch(adb, serial, apkPath) {
  const pkg = "com.commencys.app";
  const activity = `${pkg}/.MainActivity`;
  const installOut = runCommand(adb, adbArgs(serial, ["install", "-r", "-g", apkPath]), { timeout: 120000 });
  runCommand(adb, adbArgs(serial, ["shell", "am", "force-stop", pkg]));
  runCommand(adb, adbArgs(serial, ["logcat", "-c"]));
  const launchOut = runCommand(adb, adbArgs(serial, ["shell", "am", "start", "-W", "-n", activity]), { timeout: 30000 });
  const pidOut = runCommand(adb, adbArgs(serial, ["shell", "pidof", pkg])).trim();
  const pkgInfo = runCommand(adb, adbArgs(serial, ["shell", "dumpsys", "package", pkg]));
  const versionMatch = /versionName=([^\s]+)/.exec(pkgInfo);
  const crashLog = runCommand(adb, adbArgs(serial, ["logcat", "-d", "-s", "AndroidRuntime:E"]));
  return {
    installed: /Success/i.test(installOut),
    launched: /Status:\s*ok/i.test(launchOut),
    pid: pidOut || null,
    versionName: versionMatch ? versionMatch[1] : null,
    fatalCrashDetected: /FATAL EXCEPTION/i.test(crashLog),
  };
}

async function probeLiveBackend(backendUrl) {
  const clean = backendUrl.replace(/\/+$/, "");
  const endpoints = ["/health", "/health/database", "/health/dependencies"];
  const results = {};
  for (const ep of endpoints) {
    const resp = await fetch(`${clean}${ep}`, { headers: { "User-Agent": "CommensysApkVerifier/1.0" } });
    const data = await resp.json();
    results[ep] = { status: resp.status, ok: resp.ok, summary: ep === "/health/dependencies" ? data.dependencies : data };
  }
  return results;
}

async function main() {
  const opts = parseArgs(process.argv.slice(2));
  if (!fs.existsSync(opts.apk)) {
    throw new Error(`APK not found: ${opts.apk}`);
  }
  const apksigner = findApksigner(opts.sdkRoot);
  if (!apksigner) {
    throw new Error(`apksigner not found under Android SDK (${opts.sdkRoot})`);
  }
  const hashes = computeHashes(opts.apk);
  const signature = verifySignature(apksigner, opts.apk);
  const structure = inspectApkZipEntries(opts.apk);
  const report = {
    status: "ok",
    apkPath: opts.apk,
    hashes,
    signature,
    structure,
    backendUrl: opts.backend,
    liveBackend: await probeLiveBackend(opts.backend),
  };
  if (opts.install) {
    const adb = findTool(opts.sdkRoot, [
      process.platform === "win32" ? "platform-tools/adb.exe" : "platform-tools/adb",
    ]);
    if (!adb) throw new Error(`adb not found under Android SDK (${opts.sdkRoot})`);
    report.emulatorInstall = installAndLaunch(adb, opts.serial, opts.apk);
  }
  console.log(JSON.stringify(report, null, 2));
}

main().catch((err) => {
  console.error(JSON.stringify({ status: "error", message: err.message }));
  process.exit(1);
});
