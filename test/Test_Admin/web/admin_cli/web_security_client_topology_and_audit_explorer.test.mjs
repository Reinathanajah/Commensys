import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, "../../../..");
const WEB_DIR = path.join(REPO_ROOT, "web");

function createStorageMock() {
  const map = new Map();
  return {
    getItem(k) { return map.has(k) ? map.get(k) : null; },
    setItem(k, v) { map.set(k, String(v)); },
    removeItem(k) { map.delete(k); },
    clear() { map.clear(); },
  };
}

function createWebSecurityContext({ fetchHandler, search = "" } = {}) {
  const elements = new Map();
  const createdElements = [];
  const toasts = [];
  let cookieJar = "";
  let renderCalls = 0;

  function makeEl(id, extra = {}) {
    const el = {
      id,
      value: "",
      innerHTML: "",
      textContent: "",
      href: "",
      download: "",
      attrs: {},
      clicked: false,
      style: {},
      setAttribute(k, v) { this.attrs[k] = String(v); },
      getAttribute(k) { return Object.prototype.hasOwnProperty.call(this.attrs, k) ? this.attrs[k] : null; },
      click() { this.clicked = true; },
      remove() {},
      appendChild() {},
      ...extra,
    };
    if (id) elements.set(id, el);
    return el;
  }

  const documentMock = {
    get cookie() { return cookieJar; },
    set cookie(v) { cookieJar = String(v); },
    body: makeEl("body"),
    getElementById(id) { return elements.get(id) || null; },
    querySelectorAll(selector) {
      if (selector === ".topology-node") {
        return Array.from(elements.values()).filter((el) => el.isTopologyNode);
      }
      return [];
    },
    createElement(tag) {
      const el = makeEl(`created-${createdElements.length}`, { tagName: tag.toUpperCase() });
      createdElements.push(el);
      return el;
    },
  };

  const windowObj = {
    location: { origin: "http://127.0.0.1:1880", protocol: "http:", hostname: "127.0.0.1", search },
    navigator: { userAgent: "CommensysTestAgent/1.0", language: "id-ID", platform: "Win32" },
    screen: { width: 1440, height: 900 },
    sessionStorage: createStorageMock(),
    localStorage: createStorageMock(),
    COMMENSYS_API_BASE: "http://127.0.0.1:8000",
    API_BASE_URL: "http://127.0.0.1:8000",
    __commencysRenderAdmin: () => { renderCalls += 1; },
    addEventListener: () => {},
    URL: {
      createObjectURL: () => "blob:mock-export-url",
      revokeObjectURL: () => {},
    },
  };

  const sandbox = {
    window: windowObj,
    globalThis: windowObj,
    self: windowObj,
    document: documentMock,
    navigator: windowObj.navigator,
    screen: windowObj.screen,
    sessionStorage: windowObj.sessionStorage,
    localStorage: windowObj.localStorage,
    URL,
    Blob: class MockBlob {
      constructor(parts, opts) { this.parts = parts; this.type = opts?.type || ""; }
    },
    Headers,
    URLSearchParams,
    Intl,
    fetch: fetchHandler,
    showToast: (msg, level) => { toasts.push({ msg, level }); },
    console,
    setTimeout,
    clearTimeout,
  };
  windowObj.window = windowObj;
  sandbox.global = windowObj;

  const ctx = vm.createContext(sandbox);
  for (const rel of [
    "src/core/sanitize.js",
    "src/core/security/session_store.js",
    "src/core/security/auth_client.js",
    "src/core/security.js",
    "src/cad/security/security_graph_view.js",
    "src/cad/security/rate_limit_monitor.js",
    "src/cad/security/audit_explorer_view.js",
    "src/cad/security/security_events.js",
    "src/cad/cad_security_graph.js",
  ]) {
    const code = fs.readFileSync(path.join(WEB_DIR, rel), "utf8");
    vm.runInContext(code, ctx, { filename: rel });
  }

  return {
    ctx,
    win: windowObj,
    doc: documentMock,
    makeEl,
    elements,
    createdElements,
    toasts,
    getRenderCalls: () => renderCalls,
  };
}

test("CommensysSanitize escapes XSS script tags, javascript URLs, and CSV formulas", () => {
  const { win } = createWebSecurityContext({ fetchHandler: async () => new Response("{}") });
  const san = win.CommensysSanitize;

  assert.equal(san.escapeHtml('<img src=x onerror="alert(1)">'), "&lt;img src=x onerror=&quot;alert(1)&quot;&gt;");
  assert.equal(san.sanitizeUrl("javascript:alert(1)"), "#");
  assert.equal(san.sanitizeUrl("data:text/html,<script>alert(1)</script>"), "#");
  assert.equal(san.sanitizeUrl("https://commensys.ui.ac.id/cad"), "https://commensys.ui.ac.id/cad");
  assert.equal(san.sanitizeCsvCell("=cmd|'/C calc'!A0"), "'=cmd|'/C calc'!A0");
  assert.equal(san.sanitizeCsvCell("+SUM(A1:A2)"), "'+SUM(A1:A2)");
  assert.equal(san.sanitizeCsvCell("-1+2"), "'-1+2");
  assert.equal(san.sanitizeCsvCell("@HYPERLINK"), "'@HYPERLINK");
});

test("CommensysSecurity handles CSRF, adminLogin role guard, JIT token, secureFetch headers, & logout", async () => {
  const calls = [];
  let returnRole = "reporter";
  const env = createWebSecurityContext({
    fetchHandler: async (url, init = {}) => {
      calls.push({ url: String(url), method: init.method || "GET", headers: init.headers || {}, body: init.body });
      if (String(url).endsWith("/api/auth/csrf")) {
        return new Response(JSON.stringify({ csrfToken: "csrf-val-08" }), { status: 200 });
      }
      if (String(url).endsWith("/api/auth/login")) {
        return new Response(JSON.stringify({
          access_token: "jwt-admin-08",
          user: { id: "usr_admin", username: "The-Chosen-One", role: returnRole },
        }), { status: 200 });
      }
      if (String(url).endsWith("/api/auth/jit")) {
        return new Response(JSON.stringify({ jit_token: "jit-tok-08" }), { status: 200 });
      }
      if (String(url).endsWith("/api/admin/remote/control")) {
        return new Response(JSON.stringify({ status: "ok", command: "enable_strict_admin" }), { status: 200 });
      }
      return new Response(JSON.stringify({ ok: true }), { status: 200 });
    },
  });

  const sec = env.win.CommensysSecurity;
  assert.equal(sec.getApiBase(), "http://127.0.0.1:8000");

  // Reporter role rejected when trying to log into Admin CAD client
  await assert.rejects(
    () => sec.adminLogin("wahibjosh@gmail.com", "joshwahib"),
    /admin/i
  );
  assert.equal(sec.getSessionState().authenticated, false);

  // Admin login succeeds & stores session
  returnRole = "admin";
  const loginRes = await sec.adminLogin("The-Chosen-One", "J0sh_j*l3K_G4nt3ng");
  assert.equal(loginRes.user.username, "The-Chosen-One");
  assert.equal(sec.getSessionState().authenticated, true);
  assert.equal(sec.getSessionState().user.role, "admin");

  // Mutating secureFetch attaches CSRF, Bearer Authorization, and deterministic machine fingerprint
  await sec.secureFetch("/api/admin/remote/control", {
    method: "POST",
    body: JSON.stringify({ command: "enable_strict_admin" }),
  });
  const mutCall = calls.find((c) => c.url.endsWith("/api/admin/remote/control"));
  assert.ok(mutCall);
  assert.equal(mutCall.headers["X-CSRF-Token"], "csrf-val-08");
  assert.equal(mutCall.headers.Authorization, "Bearer jwt-admin-08");
  assert.match(mutCall.headers["X-Client-Fingerprint"], /^web-[0-9a-f]{6,}$/);

  // JIT elevation
  const jitTok = await sec.issueJitToken("J0sh_j*l3K_G4nt3ng");
  assert.equal(jitTok, "jit-tok-08");

  // Logout clears token and user
  sec.adminLogout();
  assert.equal(sec.getSessionState().authenticated, false);
  assert.equal(sec.getSessionState().user, null);
});

test("CadSecurityGraph renders escaped SVG topology, handles remote/Laya controls & filters/exports audit logs", async () => {
  const requests = [];
  const env = createWebSecurityContext({
    fetchHandler: async (url, init = {}) => {
      const target = String(url);
      requests.push({ url: target, method: init.method || "GET", body: init.body });
      if (target.endsWith("/api/auth/csrf")) {
        return new Response(JSON.stringify({ csrfToken: "csrf-topo" }), { status: 200 });
      }
      if (target.endsWith("/api/auth/login")) {
        return new Response(JSON.stringify({
          access_token: "jwt-topo",
          user: { id: "usr_adm_test01", username: "The-Chosen-One", role: "admin" },
        }), { status: 200 });
      }
      if (target.endsWith("/api/admin/graph")) {
        return new Response(JSON.stringify({
          summary: { total_nodes: 3, total_edges: 2, online_users: 2, incidents: 1, audit_events: 4 },
          nodes: [
            { id: "gateway:admin", kind: "gateway", label: "Gateway <script>xss</script>", status: "active", x: 100, y: 60 },
            { id: "model:laya", kind: "laya_model", label: "Laya Triage", status: "connected", x: 320, y: 60 },
            { id: "incident:INC-08", kind: "incident", label: "Kebakaran Lab", status: "accepted", x: 540, y: 60 },
          ],
          edges: [
            { id: "e1", from: "gateway:admin", to: "model:laya", relation: "CONTROLS_LAYA" },
            { id: "e2", from: "incident:INC-08", to: "model:laya", relation: "TRIAGED_BY_LAYA" },
          ],
          flows: { policy: { strict_admin_auth: false, remote_freeze: false, laya_enabled: true } },
        }), { status: 200 });
      }
      if (target.endsWith("/api/admin/security/status")) {
        return new Response(JSON.stringify({
          mode: "nodered-loopback-guarded",
          strict_admin_auth: false,
          remote_freeze: false,
          laya: { reachable: true, latency_ms: 9.4 },
          telemetry: { blocked_payloads: 2, blocked_l7: 1, rate_limited: 0, csrf_rejected: 1 },
        }), { status: 200 });
      }
      if (target.endsWith("/api/admin/laya/probe")) {
        return new Response(JSON.stringify({ url: "http://127.0.0.1:11434", reachable: true, status_code: 200, latency_ms: 8.1 }), { status: 200 });
      }
      if (target.startsWith("http://127.0.0.1:8000/api/audit/query")) {
        return new Response(JSON.stringify({
          total: 2,
          chain_valid: true,
          items: [
            { id: "a1", timestamp: "2026-11-14T10:00:00Z", actor: "The-Chosen-One", action: "remote_control", surface: "admin_remote", incident_id: "INC-08" },
            { id: "a2", timestamp: "2026-11-14T10:01:00Z", actor: "wahibjosh", action: "incident_created", surface: "reporter_app", incident_id: "INC-08" },
          ],
        }), { status: 200 });
      }
      if (target.includes("/api/audit/export")) {
        return new Response("actor,action\n'=cmd|calc,csv_probe_event\n", { status: 200 });
      }
      return new Response("{}", { status: 200 });
    },
  });

  const sec = env.win.CommensysSecurity;
  const topo = env.win.CommensysTopology;

  // Populate topology via refreshTopologyAndStatus
  await sec.adminLogin("The-Chosen-One", "J0sh_j*l3K_G4nt3ng");
  await topo.refreshTopologyAndStatus();

  const panelHtml = topo.renderSecurityAndTopologyPanel();
  assert.ok(panelHtml.includes('id="cad-topology-svg"'));
  assert.ok(!panelHtml.includes("<script>xss</script>"), "XSS in graph node label must be HTML-escaped");
  assert.ok(panelHtml.includes("&lt;script&gt;xss&lt;/script&gt;"));

  // Local audit log filtering by search query, actor, & surface
  const sampleLogs = [
    { actor: "OPERATOR", action: "remote_control", source: "admin_remote", details: "command=freeze", ticket_id: "INC-08" },
    { actor: "WAHIBJOSH", action: "incident_created", source: "reporter_app", details: "category=fire", ticket_id: "INC-08" },
  ];
  topo.state.auditFilters.q = "freeze";
  const filteredQ = topo.filterLocalAuditLogs(sampleLogs);
  assert.equal(filteredQ.length, 1);
  assert.equal(filteredQ[0].actor, "OPERATOR");

  topo.state.auditFilters.q = "";
  topo.state.auditFilters.actor = "WAHIBJOSH";
  assert.equal(topo.filterLocalAuditLogs(sampleLogs).length, 1);
  topo.state.auditFilters.actor = "ALL";

  // Wire interactive DOM elements and trigger node select, Laya probe, backend audit query, and CSV export
  const btnProbe = env.makeEl("btn-probe-laya");
  const btnQuery = env.makeEl("btn-audit-query");
  const btnExportCsv = env.makeEl("btn-audit-export-csv");
  env.makeEl("node-gw", {
    isTopologyNode: true,
    getAttribute(k) { return k === "data-node-id" ? "model:laya" : null; },
  });

  topo.bindSecurityAndTopologyEvents();
  env.elements.get("node-gw").onclick();
  assert.equal(topo.state.selectedNodeId, "model:laya");
  assert.ok(env.getRenderCalls() >= 1);

  await btnProbe.onclick();
  assert.equal(topo.state.layaProbeResult.reachable, true);

  await btnQuery.onclick();
  assert.equal(topo.state.auditResult.chain_valid, true);
  assert.equal(topo.state.auditResult.total, 2);

  await btnExportCsv.onclick();
  assert.ok(requests.some((r) => r.url.includes("/api/audit/export") && r.url.includes("fmt=csv")));
  assert.ok(env.createdElements.some((el) => el.clicked && el.download.endsWith(".csv")));

  const controlsHtml = topo.renderAuditExplorerControls();
  assert.equal(controlsHtml.includes("Semua Aktor"), false);
  assert.equal(controlsHtml.includes("Semua Sumber"), false);
  assert.equal(controlsHtml.includes("Mode Lokal / Live Filter"), false);
  assert.ok(controlsHtml.includes('placeholder="Ketik kata kunci aktivitas..."'));
  assert.ok(controlsHtml.includes("cad-log-toolbar flex items-center"));
  assert.ok(controlsHtml.includes("Export CSV") && controlsHtml.includes("Export JSON"));

  await topo.exportAudit("json");
  assert.ok(requests.some((r) => r.url.includes("/api/audit/export") && r.url.includes("fmt=json")));
  assert.ok(env.createdElements.some((el) => el.clicked && el.download.endsWith(".json")));
});
