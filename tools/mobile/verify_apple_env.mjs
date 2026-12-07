#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";

const REQUIRED_IOS_PLIST_KEYS = [
  "NSLocationWhenInUseUsageDescription",
  "NSCameraUsageDescription",
  "NSMicrophoneUsageDescription",
  "NSPhotoLibraryUsageDescription",
  "LSApplicationQueriesSchemes",
];

const REQUIRED_MACOS_ENTITLEMENTS = [
  "com.apple.security.network.client",
  "com.apple.security.device.audio-input",
  "com.apple.security.device.camera",
  "com.apple.security.personal-information.location",
];

function checkFileText(relPath) {
  const full = path.resolve(relPath);
  if (!fs.existsSync(full)) return { exists: false, text: "" };
  return { exists: true, text: fs.readFileSync(full, "utf-8") };
}

function auditIos() {
  const infoPlist = checkFileText("ios/Runner/Info.plist");
  const podfile = checkFileText("ios/Podfile");
  const pbxproj = checkFileText("ios/Runner.xcodeproj/project.pbxproj");
  const appIconContents = checkFileText("ios/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json");

  const missingKeys = REQUIRED_IOS_PLIST_KEYS.filter((k) => !infoPlist.text.includes(`<key>${k}</key>`));
  const allowsArbitraryLoads = /<key>NSAllowsArbitraryLoads<\/key>\s*<true\s*\/>/i.test(infoPlist.text);
  const hasBundleId = pbxproj.text.includes("com.commencys.app");
  const hasMinIos14 = /platform\s*:ios\s*,\s*'1[4-9]\.\d'/.test(podfile.text);
  const iconFiles = fs.existsSync(path.resolve("ios/Runner/Assets.xcassets/AppIcon.appiconset"))
    ? fs.readdirSync(path.resolve("ios/Runner/Assets.xcassets/AppIcon.appiconset")).filter((f) => f.endsWith(".png"))
    : [];

  return {
    ready:
      infoPlist.exists &&
      podfile.exists &&
      pbxproj.exists &&
      appIconContents.exists &&
      missingKeys.length === 0 &&
      !allowsArbitraryLoads &&
      hasBundleId &&
      hasMinIos14 &&
      iconFiles.length >= 10,
    infoPlistExists: infoPlist.exists,
    podfileExists: podfile.exists,
    pbxprojExists: pbxproj.exists,
    missingPrivacyKeys: missingKeys,
    strictHttpsAts: !allowsArbitraryLoads,
    bundleIdConfigured: hasBundleId,
    podfileIos14Plus: hasMinIos14,
    appIconPngCount: iconFiles.length,
  };
}

function auditMacos() {
  const infoPlist = checkFileText("macos/Runner/Info.plist");
  const debugEnt = checkFileText("macos/Runner/DebugProfile.entitlements");
  const releaseEnt = checkFileText("macos/Runner/Release.entitlements");
  const pbxproj = checkFileText("macos/Runner.xcodeproj/project.pbxproj");

  const missingRelease = REQUIRED_MACOS_ENTITLEMENTS.filter((k) => !releaseEnt.text.includes(`<key>${k}</key>`));
  const missingDebug = REQUIRED_MACOS_ENTITLEMENTS.filter((k) => !debugEnt.text.includes(`<key>${k}</key>`));
  const hasBundleId = pbxproj.text.includes("com.commencys.app");

  return {
    ready:
      infoPlist.exists &&
      debugEnt.exists &&
      releaseEnt.exists &&
      pbxproj.exists &&
      missingRelease.length === 0 &&
      missingDebug.length === 0 &&
      hasBundleId,
    infoPlistExists: infoPlist.exists,
    bundleIdConfigured: hasBundleId,
    missingReleaseEntitlements: missingRelease,
    missingDebugEntitlements: missingDebug,
  };
}

function tryRunMacosSimulatorInstall(apiBase) {
  if (process.platform !== "darwin") {
    return {
      executed: false,
      reason: `Host OS is ${process.platform}; Apple Xcode & xcrun simctl require macOS (automated via .github/workflows/apple-verify.yml on macos-latest).`,
    };
  }
  execFileSync("flutter", ["build", "ios", "--simulator", `--dart-define=API_BASE=${apiBase}`], {
    stdio: "inherit",
  });
  const devicesJson = JSON.parse(
    execFileSync("xcrun", ["simctl", "list", "devices", "available", "--json"], { encoding: "utf-8" }),
  );
  let targetUdid = "";
  for (const runtime of Object.values(devicesJson.devices || {})) {
    for (const dev of runtime) {
      if (dev.isAvailable && /iPhone/i.test(dev.name)) {
        targetUdid = dev.udid;
        break;
      }
    }
    if (targetUdid) break;
  }
  if (!targetUdid) throw new Error("No available iPhone Simulator runtime found.");
  execFileSync("xcrun", ["simctl", "boot", targetUdid], { stdio: "ignore" });
  execFileSync("xcrun", ["simctl", "bootstatus", targetUdid, "-b"], { stdio: "inherit" });
  execFileSync("xcrun", ["simctl", "install", targetUdid, "build/ios/iphonesimulator/Runner.app"], {
    stdio: "inherit",
  });
  execFileSync("xcrun", ["simctl", "launch", targetUdid, "com.commencys.app"], { stdio: "inherit" });
  return { executed: true, simulatorUdid: targetUdid, installedAndLaunched: true };
}

function main() {
  const args = process.argv.slice(2);
  const runSim = args.includes("--install-sim");
  const apiIdx = args.indexOf("--backend");
  const apiBase = apiIdx >= 0 && args[apiIdx + 1] ? args[apiIdx + 1] : "https://api.commensys.my.id";

  const ios = auditIos();
  const macos = auditMacos();
  const ciWorkflowExists = fs.existsSync(path.resolve(".github/workflows/apple-verify.yml"));
  const report = {
    status: ios.ready && macos.ready && ciWorkflowExists ? "ok" : "incomplete",
    hostPlatform: process.platform,
    ios,
    macos,
    appleCiWorkflowReady: ciWorkflowExists,
  };
  if (runSim) {
    report.simulatorVerification = tryRunMacosSimulatorInstall(apiBase);
  }
  console.log(JSON.stringify(report, null, 2));
  if (report.status !== "ok") process.exit(1);
}

main();
