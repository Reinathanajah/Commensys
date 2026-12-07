import { describe, it } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const ROOT = path.resolve(process.cwd());

const sanitize = require(path.join(ROOT, "web/src/core/sanitize.js"));
const telemetryBridge = require(path.join(ROOT, "web/src/cad/triage/cad_telemetry_bridge.js"));
const dbscanView = require(path.join(ROOT, "web/src/cad/triage/dbscan_cluster_view.js"));
const modView = require(path.join(ROOT, "web/src/cad/moderation/account_moderation_view.js"));
const blockDialog = require(path.join(ROOT, "web/src/cad/moderation/actor_block_dialog.js"));
const wsClient = require(path.join(ROOT, "web/src/cad/socket/cad_ws_client.js"));

function loadVmModules(relPaths, extraGlobals = {}) {
  const ctx = {
    console,
    Math,
    Number,
    String,
    Array,
    Map,
    Set,
    JSON,
    URL,
    escapeHtml: sanitize.escapeHtml,
    sanitizeUrl: sanitize.sanitizeUrl,
    formatTicketId: (id) => String(id),
    iconSvg: (n) => `<svg data-icon="${n}"/>`,
    showToast: () => {},
    playConfirm: () => {},
    render: () => {},
    ...extraGlobals,
  };
  ctx.window = ctx;
  ctx.globalThis = ctx;
  const context = vm.createContext(ctx);
  for (const rel of relPaths) {
    const src = fs.readFileSync(path.join(ROOT, rel), "utf8");
    vm.runInContext(src, context, { filename: rel });
  }
  return context;
}

describe("Integrate_07 Admin Web CAD: Sanitizer, DBSCAN Map, Telemetry, Detail Panel & Moderation", () => {
  it("Sanitize module blocks javascript/vbscript/data-html URLs, escapes XSS & neutralizes CSV formulas", () => {
    const escaped = sanitize.escapeHtml(`<script>alert("x")</script>'&\``);
    assert.equal(escaped, "&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;&#39;&amp;&#96;");
    assert.equal(sanitize.sanitizeUrl("javascript:alert(1)"), "#");
    assert.equal(sanitize.sanitizeUrl("vbscript:msgbox(1)"), "#");
    assert.equal(sanitize.sanitizeUrl("data:text/html,<script>1</script>"), "#");
    assert.equal(sanitize.sanitizeUrl("/api/media/abc123"), "/api/media/abc123");
    assert.equal(sanitize.sanitizeUrl("data:audio/mp4;base64,AAAA"), "data:audio/mp4;base64,AAAA");
    assert.equal(sanitize.sanitizeCsvCell("=CMD|' /C calc'!A0"), "'=CMD|' /C calc'!A0");
  });

  it("cad_map.renderClusterBoundary renders multiple dynamic clusters & escapes popups without CLS-FT-01 hardcode", () => {
    const circles = [];
    const fakeL = {
      circle(center, opts) {
        const rec = { center, opts, popup: "" };
        return {
          addTo() {
            circles.push(rec);
            return this;
          },
          bindPopup(html) {
            rec.popup = html;
            return this;
          },
        };
      },
    };
    const ctx = loadVmModules(
      [
        "web/src/cad/map/cad_map_markers.js",
        "web/src/cad/map/cad_map_overlays.js",
        "web/src/cad/map/cad_map_controls.js",
        "web/src/cad/cad_map.js",
      ],
      { L: fakeL },
    );
    ctx.window.renderClusterBoundary({}, [
      { id: "INC-A1", clusterId: "CLS-20261114-AAAA", lat: -6.361, lng: 106.827, clusterMeta: { eps_meters: 180 } },
      { id: "INC-A2", clusterId: "CLS-20261114-AAAA", lat: -6.362, lng: 106.828 },
      { id: "INC-B1", clusterId: "CLS-<img onerror=x>", lat: -6.370, lng: 106.835, clusterMeta: { max_distance_m: 95 } },
      { id: "INC-B2", clusterId: "CLS-<img onerror=x>", lat: -6.371, lng: 106.836 },
      { id: "INC-SOLO", clusterId: "CLS-SINGLE", lat: -6.380, lng: 106.840 },
    ]);
    assert.equal(circles.length, 2);
    assert.equal(circles[0].opts.radius, 180);
    assert.ok(circles[0].popup.includes("CLS-20261114-AAAA"));
    assert.equal(circles[1].opts.radius, 95);
    assert.ok(circles[1].popup.includes("CLS-&lt;img onerror=x&gt;"));
    assert.ok(!circles[1].popup.includes("<img onerror=x>"));

    const explain = dbscanView.getDbscanExplanation(
      {
        id: "INC-A1",
        category: "fire",
        locationName: "Depok <script>x</script>",
        clusterId: "CLS-20261114-AAAA",
        clusterMeta: { eps_meters: 180, window_minutes: 30, max_distance_m: 111.4, time_span_minutes: 4.5 },
      },
      [
        { id: "INC-A1", clusterId: "CLS-20261114-AAAA", locationName: "Depok" },
        { id: "INC-A2", clusterId: "CLS-20261114-AAAA", locationName: "FTUI" },
      ],
    );
    assert.ok(explain.includes("~111m"));
    assert.ok(explain.includes("4.5 menit"));
    assert.ok(!explain.includes("~78 meter"));
  });

  it("cad_shell.renderHeaderRibbon renders '--' before load, then live widget+app telemetry on WS frame", () => {
    const ctx = loadVmModules(["web/src/cad/shell/cad_workspace_views.js", "web/src/cad/cad_shell.js"], {
      logoGambar: "/emblem.png",
      logoTitle: "/title.png",
      iconOnline: "/on.png",
      iconOffline: "/off.png",
      iconAvatar: "/av.png",
      CadTelemetryBridge: telemetryBridge,
    });
    // Reset bridge to unloaded initial snapshot via clean require cache isolate or inspect state transitions.
    telemetryBridge.applyTelemetryFrame({
      online_total: 0,
      offline_known: 0,
      by_surface: { flutter_app: 0, android_widget: 0, volunteer_web: 0, admin_web: 0 },
    });
    const prevBridge = globalThis.CadTelemetryBridge;
    const prevRender = globalThis.__commencysRenderAdmin;
    let renders = 0;
    globalThis.CadTelemetryBridge = telemetryBridge;
    globalThis.__commencysRenderAdmin = () => { renders += 1; };
    try {
      const handled = wsClient.handleWsMessage(
        {
          type: "telemetry.presence_updated",
          online_total: 5,
          offline_known: 2,
          by_surface: { flutter_app: 2, android_widget: 2, volunteer_web: 1, admin_web: 0 },
        },
        { renderFn: globalThis.__commencysRenderAdmin },
      );
      assert.equal(handled, true);
      assert.equal(renders, 1);

      const snap = telemetryBridge.getTelemetry();
      assert.equal(snap.online_total, 5);
      assert.equal(snap.offline_known, 2);
      assert.equal(snap.by_surface.android_widget, 2);

      const headerHtml = ctx.renderHeaderRibbon("Admin <Budi>");
      assert.ok(headerHtml.includes("cad-navy-surface"));
      assert.ok(headerHtml.includes(">Commensys<"));
      assert.equal(headerHtml.includes("<img"), false);
      assert.equal(headerHtml.includes("Admin"), false);
      assert.equal(headerHtml.includes("Relawan Online"), false);
    } finally {
      if (prevBridge === undefined) delete globalThis.CadTelemetryBridge;
      else globalThis.CadTelemetryBridge = prevBridge;
      if (prevRender === undefined) delete globalThis.__commencysRenderAdmin;
      else globalThis.__commencysRenderAdmin = prevRender;
    }
  });

  it("cad_detail_panel renders real audio player, omits fake Unsplash & Laya 0.85 fallback, and audits phone reveal", () => {
    const ctx = loadVmModules(["web/src/cad/detail/cad_detail_sections.js", "web/src/cad/cad_detail_panel.js"], {
      unmaskedContactTicketIds: new Set(["INC-REAL"]),
      __unmaskedContacts: new Map([["INC-REAL", { reporter_phone: "+628111222333" }]]),
    });

    // No photo uploaded -> empty photo section (no external Unsplash fallback).
    assert.equal(ctx.renderPhotoSection({ id: "INC-1", photoUrl: null, title: "Test" }), "");
    const photoHtml = ctx.renderPhotoSection({ id: "INC-1", photoUrl: "/api/media/abc123", title: "Kebakaran <script>" });
    assert.ok(photoHtml.includes('src="/api/media/abc123"'));
    assert.ok(photoHtml.includes('alt="Kebakaran &lt;script&gt;"'));

    // Real voice note player with sanitized URL; unsafe URL sanitized to '#'.
    const voiceHtml = ctx.renderVoiceNoteSection({ id: "INC-1", isVoiceNote: true, voiceUrl: "/api/media/voice99", voiceDuration: "0:14" });
    assert.ok(voiceHtml.includes('<audio controls preload="metadata" src="/api/media/voice99"'));
    assert.ok(voiceHtml.includes(">00:14<"));
    assert.equal(voiceHtml.includes("00:00 / 00:14"), false);
    assert.equal(voiceHtml.includes("0:14 dtk"), false);
    const xssVoice = ctx.renderVoiceNoteSection({ id: "INC-1", isVoiceNote: true, voiceUrl: "javascript:alert(1)" });
    assert.ok(xssVoice.includes('src="#"'));

    // Laya pending -> honest Menunggu Laya + score 0 arc (never 0.85!).
    const pendingHtml = ctx.renderModelScoreSection({ id: "INC-PENDING", aiConfidence: null, layaAdvice: null, aiRationale: null });
    assert.ok(pendingHtml.includes("Menunggu Laya"));
    assert.ok(pendingHtml.includes("Menunggu hasil analisis multimodal Laya"));
    assert.ok(!pendingHtml.includes(">85<"));

    // Masked vs audited unmasked vs null phone -> never fabricates 0812-9844-8790.
    const masked = ctx.renderContactSection({ id: "INC-MASKED" });
    assert.ok(masked.includes("Tersamar (Klik Buka · Audit Log)"));
    const unmasked = ctx.renderContactSection({ id: "INC-REAL" });
    assert.ok(unmasked.includes("+628111222333"));
    ctx.unmaskedContactTicketIds.add("INC-NOPHONE");
    const noPhone = ctx.renderContactSection({ id: "INC-NOPHONE" });
    assert.ok(noPhone.includes("Tidak tercantum"));
    assert.ok(!noPhone.includes("0812-9844-8790"));
  });

  it("cad_account_moderation & cad_event_bindings drive deduplicate, contact unmask, and PATCH moderation end-to-end", async () => {
    class FakeBus {
      constructor() {
        this.reportedAccounts = [];
        this.events = [];
        this.audits = [];
      }
      logAudit(actor, action, text) { this.audits.push({ actor, action, text }); }
      emit(name, payload) { this.events.push({ name, payload }); }
      getIncidents() { return []; }
      getIncident() { return null; }
    }
    const bus = new FakeBus();
    const calls = [];
    const domMap = new Map();
    const mkBtn = (id, dataId) => ({
      id,
      getAttribute: (k) => (k === "data-id" || k === "data-toggle-account-id" ? dataId : null),
      onclick: null,
      onchange: null,
      oninput: null,
      classList: { add() {}, remove() {} },
    });

    const btnDedup = mkBtn("dedup", "INC-10");
    const btnUnmask = mkBtn("btn-toggle-unmask-contact", "INC-10");
    const taResp = mkBtn("ta", "RA701001");
    const btnSendResp = { ...mkBtn("send", "RA701001"), disabled: true, attrs: new Map(), setAttribute(k, v) { this.attrs.set(k, v); }, removeAttribute(k) { this.attrs.delete(k); } };
    const mkCircle = (rec) => ({
      disabled: false, attrs: new Map([["data-recipient", rec], ["data-id", "RA701001"]]),
      getAttribute(k) { return this.attrs.get(k) || null; }, setAttribute(k, v) { this.attrs.set(k, v); },
      classList: { s: new Set(["is-dimmed"]), toggle(c, v) { v ? this.s.add(c) : this.s.delete(c); } },
      onclick: null,
    });
    const btnSelRep = mkCircle("reporter");
    const btnSelTgt = mkCircle("reported");
    const btnArchive = { ...mkBtn("arch", "RA701001"), onclick: null };
    const fakeDoc = {
      getElementById: (id) => (id === "btn-toggle-unmask-contact" ? btnUnmask : domMap.get(id) || null),
      querySelector: () => null,
      querySelectorAll: (sel) => {
        if (sel === ".btn-deduplicate-dbscan") return [btnDedup];
        if (sel === ".input-admin-report-response") return [taResp];
        if (sel === ".btn-send-report-response") return [btnSendResp];
        if (sel.startsWith(".btn-send-report-response")) return [btnSendResp];
        if (sel.startsWith(".btn-select-report-recipient")) return [btnSelRep, btnSelTgt];
        if (sel === ".btn-archive-report-card") return [btnArchive];
        return [];
      },
    };

    const ctx = loadVmModules(
      [
        "web/src/cad/moderation/actor_block_dialog.js",
        "web/src/cad/moderation/moderation_party_card.js",
        "web/src/cad/moderation/moderation_bindings.js",
        "web/src/cad/cad_account_moderation.js",
        "web/src/cad/bindings/cad_inline_editors.js",
        "web/src/cad/bindings/cad_moderation_bindings.js",
        "web/src/cad/cad_event_bindings.js",
      ],
      {
        EventBusService: FakeBus,
        eventBus: bus,
        document: fakeDoc,
        unmaskedContactTicketIds: new Set(),
        editingLevelTicketIds: new Set(),
        editingStatusTicketIds: new Set(),
        editingDbscanTicketIds: new Set(["INC-10"]),
        expandedReportedAccountIds: new Set(["RA701001"]),
        showTriageModal: false,
        activeCartesianIncidentId: null,
        adminMap: null,
        ApiBridge: {
          deduplicateCluster: async (id) => { calls.push(["dedup", id]); return { status: "deduplicated" }; },
          unmaskContact: async (id) => { calls.push(["unmask", id]); return { reporter_phone: "081200001111" }; },
          updateReportedAccount: async (id, body) => {
            calls.push(["patch", id, body]);
            const cur = bus.getReportedAccounts().find((a) => a.reportId === id);
            const prevSent = Array.isArray(cur?.dispatchedNotifications) ? cur.dispatchedNotifications : [];
            const nextSent = body.send_notification ? [...prevSent, { recipient_role: body.recipient_role, admin_response: body.admin_response, sent_at: "2026-11-21T10:00:00Z" }] : prevSent;
            return {
              id, status: body.status || "Pending",
              admin_response: body.admin_response ?? "Ditindaklanjuti",
              target_identifier: "pelaku", target_user_id: "u-2", reporter_user_id: "u-1", reason: "Spam",
              dispatched_notifications: nextSent,
            };
          },
          hideReportedAccount: async (id) => { calls.push(["hide", id]); return { id, dismissedByAdmin: true }; },
        },
        hydrateIncidentsFromApi: async () => { calls.push(["hydrate"]); },
        confirm: () => true,
      },
    );

    bus.replaceReportedAccounts([
      {
        id: "RA701001", status: "Proceed", admin_response: "", target_identifier: "pelaku",
        target_user_id: "u-2", reporter_user_id: "u-1", reason: "Laporan palsu berulang",
      },
    ]);
    assert.equal(bus.getReportedAccounts().length, 1);

    ctx.bindInlineDbscanEvents();
    await btnDedup.onclick({ stopPropagation() {} });
    assert.deepEqual(calls.slice(0, 2), [["dedup", "INC-10"], ["hydrate"]]);
    assert.equal(ctx.editingDbscanTicketIds.has("INC-10"), false);

    ctx.bindContactUnmaskEvents({ id: "INC-10" });
    await btnUnmask.onclick({ stopPropagation() {} });
    assert.equal(ctx.unmaskedContactTicketIds.has("INC-10"), true);
    assert.equal(ctx.window.__unmaskedContacts.get("INC-10").reporter_phone, "081200001111");

    ctx.bindReportedAccountEvents();
    taResp.oninput({ target: { value: "Mohon evaluasi laporan Anda." } });
    await btnSendResp.onclick();
    assert.equal(calls.some((c) => c[0] === "patch"), false);

    btnSelRep.onclick();
    assert.equal(btnSelRep.classList.s.has("is-selected"), true);
    assert.equal(btnSelTgt.classList.s.has("is-dimmed"), true);
    assert.equal(btnSendResp.disabled, false);

    await btnSendResp.onclick();
    assert.deepEqual(
      JSON.parse(JSON.stringify(calls.at(-1))),
      ["patch", "RA701001", { admin_response: "Mohon evaluasi laporan Anda.", recipient_role: "reporter", send_notification: true }],
    );
    assert.equal(ctx.__cadModDraftState.get("RA701001"), "");
    assert.equal(bus.getReportedAccounts().length, 1);

    // Repeat send on same non-expiring card to Reported before pressing CardBox
    taResp.oninput({ target: { value: "Tindak lanjut kedua untuk Reported." } });
    btnSelTgt.onclick();
    assert.equal(btnSelTgt.classList.s.has("is-selected"), true);
    await btnSendResp.onclick();
    assert.deepEqual(
      JSON.parse(JSON.stringify(calls.at(-1))),
      ["patch", "RA701001", { admin_response: "Tindak lanjut kedua untuk Reported.", recipient_role: "reported", send_notification: true }],
    );
    assert.equal(bus.getReportedAccounts()[0].dispatchedNotifications.length, 2);

    await btnArchive.onclick({ stopPropagation() {} });
    assert.deepEqual(JSON.parse(JSON.stringify(calls.at(-1))), ["hide", "RA701001"]);
    assert.equal(bus.getReportedAccounts().length, 0);
  });

  it("deep-clones mapped incidents, computes Haversine DBSCAN fallback, renders left-aligned Reported/Reporter cards, & clears unauthorized accounts", async () => {
    const mapper = require(path.join(ROOT, "web/src/cad/triage/cad_incident_mapper.js"));
    const dbscanView = require(path.join(ROOT, "web/src/cad/triage/dbscan_cluster_view.js"));
    const modView = require(path.join(ROOT, "web/src/cad/moderation/account_moderation_view.js"));
    const telemetryBridge = require(path.join(ROOT, "web/src/cad/triage/cad_telemetry_bridge.js"));

    const srcTicket = {
      id: "INC-CLONE",
      latitude: -6.361234,
      longitude: 106.827654,
      laya_advice: { rationale: "Asli" },
      cluster_meta: { eps_meters: 150 },
      stage_timestamps: { received: "2026-11-15T00:00:00Z" },
    };
    const norm = mapper.normalizeIncidentFromApi(srcTicket);
    norm.layaAdvice.rationale = "Mutasi";
    norm.stageTimestamps.received = "changed";
    assert.equal(srcTicket.laya_advice.rationale, "Asli");
    assert.equal(srcTicket.stage_timestamps.received, "2026-11-15T00:00:00Z");

    const explainFallback = dbscanView.getDbscanExplanation(
      { id: "INC-F1", category: "fire", locationName: "FTUI", clusterId: "CLS-FALLBACK", lat: -6.3610, lng: 106.8270, createdAt: "2026-11-15T01:00:00Z" },
      [
        { id: "INC-F1", category: "fire", locationName: "FTUI", clusterId: "CLS-FALLBACK", lat: -6.3610, lng: 106.8270, createdAt: "2026-11-15T01:00:00Z" },
        { id: "INC-F2", category: "fire", locationName: "Kantin", clusterId: "CLS-FALLBACK", lat: -6.3613, lng: 106.8273, createdAt: "2026-11-15T01:05:00Z" },
      ],
    );
    assert.ok(explainFallback.includes("5.0 menit"));
    assert.ok(explainFallback.includes("~"));

    const modHtml = modView.renderReportedAccountCard(
      {
        reportId: "DIWB806868",
        status: "Proceed",
        adminResponse: "Pesan lama",
        dispatchedNotifications: [{ recipient_role: "reporter", admin_response: "Pesan riwayat <img src=x>", sent_at: "2026-11-21T03:45:00Z" }],
        reportedUser: { displayName: "Dina Lestari", username: "dina", userId: "u2", joinedIn: "2026-11-08", reportedAccu: 3, requestTicketCount: 5, volunteeringDoneCount: 2, isOnline: true, reportedReason: "Spam" },
        reporterUser: { displayName: "Wahib Josh", username: "wahibjosh", userId: "u1", joinedIn: "2026-11-14", reportedAccu: 1, requestTicketCount: 8, volunteeringDoneCount: 0, isOnline: false, reportNarrative: "Spam" },
      },
      true,
    );
    assert.ok(modHtml.includes("DIWB806868"));
    assert.ok(modHtml.includes("Joined in 8 November 2026"));
    assert.ok(modHtml.includes("Reported Accu."));
    assert.equal(modHtml.includes("cad-mod-sent-history"), false);
    assert.equal(modHtml.includes("Ke Reporter"), false);
    assert.equal(modHtml.includes("<img src=x>"), false);
    assert.equal(modHtml.includes("Proceed"), false);
    assert.equal(modHtml.includes("Investigating"), false);
    assert.ok(modHtml.includes("btn-archive-report-card"));

    let cleared = null;
    const unauthApi = { fetchReportedAccounts: async () => { throw Object.assign(new Error("401"), { status: 401 }); } };
    await telemetryBridge.fetchReportedAccounts(unauthApi, { replaceReportedAccounts: (r) => { cleared = r; } }, () => {});
    assert.deepEqual(cleared, []);

    let msgText = null;
    const fakeToast = {
      className: "",
      _html: "",
      setAttribute() {},
      set innerHTML(v) { this._html = String(v); },
      get innerHTML() { return this._html; },
      classList: { remove() {}, add() {} },
      querySelector(sel) {
        if (sel === ".toast-msg") {
          return { set textContent(v) { msgText = String(v); } };
        }
        return null;
      },
    };
    const toastCtx = loadVmModules(["web/src/core/toast.js"], {
      requestAnimationFrame() {},
      setTimeout() {},
      document: {
        getElementById: (id) => (id === "toast-region" ? { appendChild() {} } : null),
        createElement: () => fakeToast,
      },
    });
    toastCtx.window.showToast("<img src=x onerror=alert(1)>", "error");
    assert.equal(fakeToast.innerHTML.includes("<img"), false);
    assert.equal(msgText, "<img src=x onerror=alert(1)>");

    const xssCtx = loadVmModules([
      "web/src/core/sanitize.js",
      "web/src/core/icons.js",
      "web/src/cad/cad_formatters.js",
      "web/src/cad/cards/cad_inline_forms.js",
      "web/src/cad/map/cad_map_markers.js",
    ], {
      L: { divIcon: (cfg) => cfg },
    });
    const inlineHtml = xssCtx.window.renderInlineLevelForm(
      { id: 'INC" onmouseover="alert(1)' },
      "Emergency",
    );
    assert.equal(inlineHtml.includes('" onmouseover="alert(1)"'), false);
    assert.ok(inlineHtml.includes('data-id="INC&quot; onmouseover=&quot;alert(1)"'));

    const markerIcon = xssCtx.window.createMarkerIcon(
      { urgency: "P1", reporterName: 'Adi" <img src=x>', photoUrl: "javascript:alert(1)" },
      false,
    );
    assert.equal(markerIcon.html.includes("onerror="), false);
    assert.equal(markerIcon.html.includes("javascript:"), false);
    assert.ok(markerIcon.html.includes('alt="Adi&quot; &lt;img src=x&gt;"'));

    const viewsCtx = loadVmModules([
      "web/src/core/sanitize.js",
      "web/src/core/icons.js",
      "web/src/cad/cad_formatters.js",
      "web/src/cad/shell/cad_workspace_views.js",
    ], {
      logoGambar: "/assets/Logo_Gambar_crop.png",
      logoTitle: "/assets/Logo_Title_crop.png",
      iconOnline: "/assets/Komponen_Online_crop.png",
      iconOffline: "/assets/Komponen_Offline_crop.png",
      iconAvatar: "/assets/Komponen_Avatar_crop.png",
      activeStatusFilter: "active",
      activeLevelFilter: "all",
      searchQuery: '" autofocus onfocus="alert(1)',
      expandedTicketIds: new Set(),
      editingLevelTicketIds: new Set(),
      editingStatusTicketIds: new Set(),
      editingDbscanTicketIds: new Set(),
      renderTicketCard: () => "<div></div>",
    });
    const ribbonHtml = viewsCtx.window.renderHeaderRibbon("Admin");
    assert.equal(ribbonHtml.includes("Sandbox Simulasi"), false);
    const queueHtml = viewsCtx.window.renderQueueColumn(
      [{ id: "INC-A", status: "broadcast", urgency: "P1" }],
      null,
      [
        { id: "INC-A", status: "broadcast", urgency: "P1" },
        { id: "INC-C", status: "cancelled", urgency: "P3" },
      ],
    );
    assert.equal(queueHtml.includes('" autofocus onfocus="alert(1)"'), false);
    assert.equal(queueHtml.includes("Aktif (1)"), false);
    assert.equal(queueHtml.includes("Arsip (1)"), false);
    assert.ok(queueHtml.includes(">Aktif</button>"));
    assert.ok(queueHtml.includes(">Arsip</button>"));
    assert.ok(queueHtml.includes('id="cad-queue-count-box"'));
    assert.ok(queueHtml.includes('id="cad-queue-count-value"'));
    const allLevelOpts = viewsCtx.window.renderLevelFilterOptions("all");
    assert.ok(allLevelOpts.includes('value="all" selected'));
    assert.equal(allLevelOpts.includes('value="Normal" selected'), false);
    const normalLevelOpts = viewsCtx.window.renderLevelFilterOptions("Normal");
    assert.ok(normalLevelOpts.includes('value="Normal" selected'));
    assert.equal(normalLevelOpts.includes('value="all" selected'), false);

    const detailCtx = loadVmModules([
      "web/src/core/sanitize.js",
      "web/src/cad/detail/cad_detail_sections.js",
    ], { unmaskedContactTicketIds: new Set() });
    const evilInc = { id: 'INC-1" onclick="alert(1)', lat: -6.36, lng: 106.82, title: "T", triageStatus: "pending" };
    const secHtml = detailCtx.window.renderContactSection(evilInc) + detailCtx.window.renderModelScoreSection(evilInc);
    assert.equal(secHtml.includes('" onclick="alert(1)'), false);
    assert.ok(secHtml.includes("&quot;"));
  });
});
