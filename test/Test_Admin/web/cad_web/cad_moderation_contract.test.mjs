import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const ROOT = path.resolve(process.cwd());

const sanitize = require(path.join(ROOT, "web/src/core/sanitize.js"));
globalThis.escapeHtml = sanitize.escapeHtml;
globalThis.sanitizeUrl = sanitize.sanitizeUrl;
globalThis.formatTicketId = (id) => String(id);
globalThis.iconSvg = () => "<svg/>";

const telemetryBridge = require(path.join(ROOT, "web/src/cad/triage/cad_telemetry_bridge.js"));
const dbscanView = require(path.join(ROOT, "web/src/cad/triage/dbscan_cluster_view.js"));
const modView = require(path.join(ROOT, "web/src/cad/moderation/account_moderation_view.js"));
const blockDialog = require(path.join(ROOT, "web/src/cad/moderation/actor_block_dialog.js"));
const wsClient = require(path.join(ROOT, "web/src/cad/socket/cad_ws_client.js"));

test("DbscanClusterView escapes XSS and uses real clusterMeta without hardcoded mock bounds", () => {
  const inc = {
    id: "INC-10",
    category: "fire",
    locationName: "Depok <img src=x onerror=alert(1)>",
    clusterId: "CLS-20261114-ABC123",
    clusterMeta: { eps_m: 150, window_minutes: 30, max_distance_m: 42.3, span_minutes: 1.5 },
  };
  const peer = { id: "INC-11", clusterId: "CLS-20261114-ABC123", locationName: "Margonda <img src=x onerror=alert(1)>" };
  const html = dbscanView.renderInlineDbscanDropdown(inc, [inc, peer]);
  assert.ok(!html.includes("<img src=x"));
  assert.ok(html.includes("&lt;img src=x"));
  assert.ok(html.includes("42m"));
  assert.ok(!html.includes("CLS-FT-01"));
  assert.ok(!html.includes("~78 meter"));
});

test("AccountModerationView escapes payloads, removes Investigating/Proceed, shows left-aligned profiles, Reported Accu., CardBox & gated circles", () => {
  const card = modView.renderReportedAccountCard(
    {
      reportId: "DIWB806868",
      status: "Pending",
      adminResponse: "",
      reportedUser: {
        displayName: "<script>xss()</script>",
        username: "<script>xss()</script>",
        userId: "u-9",
        phone: null,
        email: "u9@example.com",
        reportedCount: 2,
        reportedAccu: 2,
        requestTicketCount: 4,
        volunteeringDoneCount: 1,
        isOnline: true,
        reportedReason: "Spamming <b onclick=evil()>",
      },
      reporterUser: { displayName: "Wahib Josh", username: "wahibjosh", userId: "u-1", phone: null, email: null, reportedCount: 1, reportedAccu: 1, requestTicketCount: 3, volunteeringDoneCount: 2, isOnline: false, reportNarrative: "Spamming <b onclick=evil()>" },
    },
    true,
  );
  assert.ok(!card.includes("<script>"));
  assert.ok(card.includes("&lt;script&gt;"));
  assert.equal(card.includes("Investigating"), false);
  assert.equal(card.includes("Proceed"), false);
  assert.ok(card.includes("justify-start"));
  assert.ok(card.includes("Reported Accu."));
  assert.ok(card.includes("btn-archive-report-card"));
  assert.ok(card.includes("btn-select-report-recipient"));
  assert.ok(card.includes("btn-send-report-response is-dimmed"));
  assert.ok(!card.includes("+6289681711280"));

  const auditFmt = require(path.join(ROOT, "web/src/cad/audit/cad_audit_formatter.js"));
  const fmtNotify = auditFmt.formatAuditDetails({ action: "reported_account_notify", incident_id: "DIWB806868", detail: { recipient_role: "reported", recipient_display_name: "Wahib Josh" } });
  assert.ok(fmtNotify.includes("DIWB806868") && fmtNotify.includes("Reported") && fmtNotify.includes("Wahib Josh"));
});

test("CadTelemetryBridge & CadWsClient handle multi-surface presence and cluster updates", () => {
  globalThis.CadTelemetryBridge = telemetryBridge;
  let rendered = 0;
  const handled = wsClient.handleWsMessage(
    { type: "telemetry.presence_updated", online_total: 4, offline_known: 2, by_surface: { flutter_app: 2, android_widget: 1, admin_web: 1 } },
    { renderFn: () => { rendered += 1; } },
  );
  assert.equal(handled, true);
  assert.equal(rendered, 1);
  assert.equal(telemetryBridge.getTelemetry().online_total, 4);
  assert.equal(telemetryBridge.getTelemetry().by_surface.android_widget, 1);
});

test("ActorBlockDialog confirms suspension before PATCH /api/reported-accounts", async () => {
  let called = false;
  globalThis.confirm = () => false;
  const cancelled = await blockDialog.applyModerationDecision("RPT-001", "Suspended", undefined, {
    apiBridge: { updateReportedAccount: async () => { called = true; } },
  });
  assert.equal(cancelled.cancelled, true);
  assert.equal(called, false);

  globalThis.confirm = () => true;
  const ok = await blockDialog.applyModerationDecision("RPT-001", "Suspended", "Akun ditangguhkan", {
    apiBridge: { updateReportedAccount: async (id, body) => ({ id, ...body }) },
  });
  assert.equal(ok.ok, true);
});

test("Static CAD templates purged hardcoded Bagian 07 mocks", () => {
  const mapSrc = fs.readFileSync(path.join(ROOT, "web/src/cad/cad_map.js"), "utf8");
  const detailSrc = fs.readFileSync(path.join(ROOT, "web/src/cad/cad_detail_panel.js"), "utf8");
  const shellSrc = fs.readFileSync(path.join(ROOT, "web/src/cad/cad_shell.js"), "utf8");
  assert.ok(!mapSrc.includes("CLS-FT-01"));
  assert.ok(!detailSrc.includes("0812-9844-8790"));
  assert.ok(!detailSrc.includes("0:08"));
  assert.ok(detailSrc.includes("<audio controls"));
  assert.ok(shellSrc.includes("CadTelemetryBridge"));
});
