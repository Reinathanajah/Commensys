import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const WEB_DIR = path.resolve(__dirname, "../../../../web");

function createConsoleContext(adminUser) {
  let renders = 0;
  const storage = new Map();
  const ctx = {
    URL,
    console,
    setTimeout,
    clearTimeout,
    sessionStorage: {
      getItem: (k) => (storage.has(k) ? storage.get(k) : null),
      setItem: (k, v) => storage.set(k, String(v)),
      removeItem: (k) => storage.delete(k),
    },
    location: { origin: "http://127.0.0.1:1880", port: "1880" },
    document: { getElementById: () => null, querySelectorAll: () => [] },
    CommensysSecurity: {
      authenticated: true,
      user: adminUser,
      getSessionState: () => ({ authenticated: true, user: adminUser }),
      secureFetch: async () => new Response("{}", { status: 200 }),
    },
    __commencysRenderAdmin: () => { renders += 1; },
    module: { exports: {} },
    exports: {},
  };
  ctx.window = ctx;
  ctx.globalThis = ctx;
  vm.createContext(ctx);
  for (const rel of [
    "src/cad/security/security_graph_view.js",
    "src/cad/security/rate_limit_monitor.js",
    "src/cad/security/audit_explorer_view.js",
    "src/cad/security/security_events.js",
    "src/cad/cad_security_graph.js",
    "src/cad/socket/cad_ws_router.js",
  ]) {
    vm.runInContext(fs.readFileSync(path.join(WEB_DIR, rel), "utf8"), ctx, { filename: rel });
  }
  return { ctx, getRenders: () => renders };
}

test("Multiple open Admin Consoles synchronize live config updates and reject stale versions", () => {
  const consoleA = createConsoleContext({ id: "usr_adm_alpha", display_name: "The-Chosen-One", role: "admin" });
  const consoleB = createConsoleContext({ id: "usr_adm_beta", display_name: "The-Chosen-One", role: "admin" });

  const frameV2 = {
    type: "admin.graph_updated",
    version: 2,
    updated_by: "usr_adm_alpha",
    flows: {
      schema: "commensys-nodered-flows-v1",
      version: 2,
      updated_by: "usr_adm_alpha",
      policy: {
        laya_enabled: true,
        laya_base_url: "http://127.0.0.1:11434",
        laya_timeout_s: 8.0,
        dbscan_auto_link: false,
        strict_admin_auth: true,
        remote_freeze: false,
      },
      nodes: [],
      edges: [],
    },
  };

  assert.equal(consoleA.ctx.CadWsRouter.routeWsMessage(frameV2, { renderFn: consoleA.ctx.__commencysRenderAdmin }), true);
  assert.equal(consoleB.ctx.CadWsRouter.routeWsMessage(frameV2, { renderFn: consoleB.ctx.__commencysRenderAdmin }), true);

  assert.equal(consoleA.ctx.CommensysTopology.state.configVersion, 2);
  assert.equal(consoleB.ctx.CommensysTopology.state.configVersion, 2);
  assert.equal(consoleB.ctx.CommensysTopology.state.graph.flows.policy.dbscan_auto_link, false);
  assert.equal(consoleB.ctx.CommensysTopology.state.securityStatus.laya_timeout_s, 8.0);
  assert.ok(consoleB.getRenders() >= 1);

  const htmlB = consoleB.ctx.renderSecurityAndTopologyPanel();
  assert.match(htmlB, /Config v2/);
  assert.match(htmlB, /The-Chosen-One/);
  assert.match(htmlB, /usr_adm_beta/);

  // Remote control freeze v3 overrides v2, and stale v1 frame is ignored monotonically
  const frameFreezeV3 = {
    type: "admin.remote_control",
    command: "freeze",
    version: 3,
    flows: {
      ...frameV2.flows,
      version: 3,
      policy: { ...frameV2.flows.policy, remote_freeze: true },
    },
  };
  assert.equal(consoleB.ctx.CadWsRouter.routeWsMessage(frameFreezeV3), true);
  assert.equal(consoleB.ctx.CommensysTopology.state.configVersion, 3);
  assert.equal(consoleB.ctx.CommensysTopology.state.securityStatus.remote_freeze, true);

  const staleV1 = { ...frameV2, version: 1, flows: { ...frameV2.flows, version: 1 } };
  assert.equal(consoleB.ctx.CommensysTopology.applyLiveAdminFrame(staleV1), false);
  assert.equal(consoleB.ctx.CommensysTopology.state.configVersion, 3);
});
