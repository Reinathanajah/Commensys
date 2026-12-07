// Playwright E2E orchestrator booting isolated FastAPI (:18100), Flutter Wasm (:18180), & Admin CLI (:18880).
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { chromium, defineConfig } from "@playwright/test";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(__dirname, "../..");
const TMP_ROOT = path.join(REPO_ROOT, ".local/e2e-tmp");
fs.mkdirSync(TMP_ROOT, { recursive: true });

const API_PORT = process.env.E2E_API_PORT || "18100";
const FLUTTER_PORT = process.env.E2E_FLUTTER_PORT || "18180";
const ADMIN_PORT = process.env.E2E_ADMIN_PORT || "18880";

const winVenvPy = path.join(REPO_ROOT, ".venv/Scripts/python.exe");
const posixVenvPy = path.join(REPO_ROOT, ".venv/bin/python");
const PYTHON_BIN = process.env.E2E_PYTHON || (fs.existsSync(winVenvPy) ? winVenvPy : fs.existsSync(posixVenvPy) ? posixVenvPy : "python");

const CHROME_FALLBACK = ["C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe", "/usr/bin/chromium", "/usr/bin/google-chrome"].find((p) => fs.existsSync(p));
const PW_EXEC = chromium.executablePath();
const USE_CHROME_FALLBACK = !fs.existsSync(PW_EXEC) && Boolean(CHROME_FALLBACK);

const sharedEnv = {
  ...process.env,
  PYTHONPYCACHEPREFIX: path.join(REPO_ROOT, ".pycache/bytecode"),
  E2E_API_PORT: API_PORT,
  E2E_FLUTTER_PORT: FLUTTER_PORT,
  E2E_ADMIN_PORT: ADMIN_PORT,
  E2E_TMP_DIR: TMP_ROOT,
  E2E_ADMIN_DATA_DIR: path.join(TMP_ROOT, "admin-data"),
};

export default defineConfig({
  testDir: "./specs",
  fullyParallel: false,
  workers: 1,
  retries: process.env.CI ? 1 : 0,
  timeout: 75_000,
  expect: { timeout: 15_000 },
  outputDir: "../../.local/e2e-artifacts/test-results",
  reporter: [["list"], ["json", { outputFile: "../../.local/e2e-artifacts/results.json" }]],
  use: {
    baseURL: `http://127.0.0.1:${FLUTTER_PORT}`,
    viewport: { width: 1366, height: 820 },
    trace: "retain-on-failure",
    screenshot: "only-on-failure",
    ...(USE_CHROME_FALLBACK ? { launchOptions: { executablePath: CHROME_FALLBACK } } : {}),
  },
  webServer: [
    {
      command: `"${PYTHON_BIN}" -B test/Test_E2E_Browser/helpers/e2e_backend_boot.py`,
      cwd: REPO_ROOT,
      env: sharedEnv,
      url: `http://127.0.0.1:${API_PORT}/health`,
      reuseExistingServer: false,
      timeout: 30_000,
    },
    {
      command: `"${PYTHON_BIN}" -B backend/scripts/serve_flutter_8080.py --port ${FLUTTER_PORT}`,
      cwd: REPO_ROOT,
      env: sharedEnv,
      url: `http://127.0.0.1:${FLUTTER_PORT}/manifest.json`,
      reuseExistingServer: false,
      timeout: 20_000,
    },
    {
      command: `"${process.execPath}" test/Test_E2E_Browser/helpers/e2e_admin_boot.mjs`,
      cwd: REPO_ROOT,
      env: sharedEnv,
      url: `http://127.0.0.1:${ADMIN_PORT}/runtime-config.js`,
      reuseExistingServer: false,
      timeout: 30_000,
    },
  ],
});
