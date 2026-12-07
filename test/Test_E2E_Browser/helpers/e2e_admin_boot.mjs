// Isolated Admin CAD CLI loopback launcher for Playwright E2E specs.
import fs from "node:fs";
import path from "node:path";
import process from "node:process";
import { authenticateAdminAndFetchBundle, startLoopbackAdminServer } from "../../../tools/commencys_admin_cli.mjs";

const backendPort = process.env.E2E_API_PORT || "18100";
const adminPort = Number(process.env.E2E_ADMIN_PORT || "18880");
const backendUrl = `http://127.0.0.1:${backendPort}`;
const dataDir = path.resolve(process.env.E2E_ADMIN_DATA_DIR || path.join(process.cwd(), "../../.local/e2e-tmp/admin-data"));
const username = process.env.SEED_ADMIN_DISPLAY_NAME || "The-Chosen-One";
const password = process.env.SEED_ADMIN_PASSWORD || "J0sh_j*l3K_G4nt3ng";

async function waitBackendReady(retries = 60) {
  for (let idx = 0; idx < retries; idx += 1) {
    try {
      const res = await fetch(`${backendUrl}/health`);
      if (res.ok) return;
    } catch (_) {}
    await new Promise((r) => setTimeout(r, 250));
  }
  throw new Error(`Timed out waiting for E2E backend at ${backendUrl}/health`);
}

async function boot() {
  fs.rmSync(dataDir, { recursive: true, force: true });
  fs.mkdirSync(dataDir, { recursive: true });
  await waitBackendReady();
  const installed = await authenticateAdminAndFetchBundle({ backendUrl, username, password, dataDir, port: adminPort, host: "127.0.0.1" });
  const server = await startLoopbackAdminServer({
    host: "127.0.0.1",
    port: adminPort,
    backendUrl,
    webDir: path.join(installed.dataDir, "package"),
    dataDir: installed.dataDir,
    cliBearerToken: installed.login.access_token,
  });
  console.log(`E2E Admin CAD ready on http://127.0.0.1:${server.address()?.port ?? adminPort}/`);
}

boot().catch((err) => {
  console.error(`[e2e-admin-boot] ${err.message}`);
  process.exit(1);
});
