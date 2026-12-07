import { describe, it } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const ROOT = path.resolve(process.cwd());
const sanitize = require(path.join(ROOT, "web/src/core/sanitize.js"));

function loadCadVm(relPaths, extraGlobals = {}) {
  const ctx = {
    console,
    Math,
    Number,
    String,
    Array,
    Map,
    Set,
    Date,
    JSON,
    escapeHtml: sanitize.escapeHtml,
    sanitizeUrl: sanitize.sanitizeUrl,
    authorizeMediaUrl: (u) => sanitize.sanitizeUrl(u),
    iconSvg: (n, cls = "") => `<svg data-icon="${n}" class="${cls}"></svg>`,
    iconTangan: "/assets/Komponen_Tangan_crop.png",
    iconOnline: "/assets/Komponen_Online_crop.png",
    iconOffline: "/assets/Komponen_Offline_crop.png",
    iconAvatar: "/assets/Komponen_Avatar_crop.png",
    logoGambar: "/assets/Logo_Gambar_crop.png",
    logoTitle: "/assets/Logo_Title_crop.png",
    activeStatusFilter: "active",
    activeLevelFilter: "all",
    searchQuery: "",
    expandedTicketIds: new Set(["INC-1"]),
    editingLevelTicketIds: new Set(),
    editingStatusTicketIds: new Set(),
    editingDbscanTicketIds: new Set(),
    expandedReportedAccountIds: new Set(["RPT-1"]),
    unmaskedContactTicketIds: new Set(),
    activeCartesianIncidentId: null,
    eventBus: {
      getReportedAccounts: () => [
        {
          reportId: "RPT-1",
          status: "Pending",
          adminResponse: "",
          reportedUser: {
            username: "target_user",
            userId: "usr-99",
            phone: "+6281234",
            email: "target@example.com",
            reportedCount: 1,
            respondedCount: 0,
            joinedIn: "2026-01-01",
            reportedReason: "Spam",
          },
          reporterUser: {
            username: "pelapor_user",
            userId: "usr-10",
            phone: null,
            email: null,
            reportedCount: 0,
            respondedCount: 1,
            joinedIn: "2026-01-02",
            reportNarrative: "Spam berulang",
          },
        },
      ],
    },
    ...extraGlobals,
  };
  ctx.window = ctx;
  ctx.globalThis = ctx;
  vm.createContext(ctx);
  for (const rel of relPaths) {
    vm.runInContext(fs.readFileSync(path.join(ROOT, rel), "utf8"), ctx, { filename: rel });
  }
  return ctx;
}

describe("Admin CAD Left & Right Panel Black-Surface Contrast Conversion", () => {
  it("converts all pale-blue cells, headers, and filter pills in left and right panels to black/white while keeping white rows", () => {
    const ctx = loadCadVm([
      "web/src/cad/cad_formatters.js",
      "web/src/cad/cards/cad_inline_forms.js",
      "web/src/cad/cards/cad_reporter_profile_card.js",
      "web/src/cad/bindings/cad_reporter_delete_action.js",
      "web/src/cad/bindings/cad_reporter_profile_bindings.js",
      "web/src/cad/triage/dbscan_cluster_view.js",
      "web/src/cad/cad_cards.js",
      "web/src/cad/detail/cad_detail_sections.js",
      "web/src/cad/triage/cad_hitl_panel.js",
      "web/src/cad/cad_detail_panel.js",
      "web/src/cad/audit/cad_audit_formatter.js",
      "web/src/cad/cad_audit_triage.js",
      "web/src/cad/moderation/account_moderation_view.js",
      "web/src/cad/shell/cad_workspace_views.js",
      "web/src/cad/cad_shell.js",
    ]);

    const incSelected = {
      id: "INC-1",
      title: "Banjir Luapan Kali",
      reporterName: "Fikri Pratama",
      urgencySource: "reporter",
      category: "sos",
      aiCategory: "sos",
      aiConfidence: 0.92,
      urgency: "P1",
      locationName: "Jembatan Kemiri Muka",
      timestamp: "09.25.13",
      clusterId: "CLS-1",
      status: "broadcast",
      triageStatus: "completed",
      lat: -6.355,
      lng: 106.838,
      accuracyMeters: 12,
      narrative: "Debit air naik cepat.",
      photoUrl: "/api/media/p1",
      isVoiceNote: true,
      voiceUrl: "/api/media/v1",
      voiceDuration: "10",
    };
    const incPlain = { ...incSelected, id: "INC-2", clusterId: null };

    const queueHtml = ctx.renderQueueColumn([incSelected, incPlain], incSelected, [incSelected, incPlain]);
    const detailHtml = ctx.getDetailColumnHtml(incSelected, [
      { time: "09:00:00", actor: "SYSTEM", action: "LAPORAN_TERDAFTAR" },
      { time: "09:01:00", actor: "OPERATOR", action: "AKSES_KONTAK" },
    ]);

    for (const html of [queueHtml, detailHtml]) {
      assert.equal(/#(a2c2e8|eaf1f8|f4f8fd|84a7ce)/i.test(html), false);
    }

    assert.ok(queueHtml.includes("cad-pill-navy text-white font-bold"));
    assert.ok(queueHtml.includes("ticket-toggle-header flex items-center justify-between px-3.5 py-2.5 cursor-pointer select-none transition-colors cad-navy-surface text-white"));
    assert.ok(queueHtml.includes("cad-navy-surface text-white border-b cad-navy-border"));
    assert.ok(queueHtml.includes("bg-white border-b border-gray-300"));
    assert.ok(queueHtml.includes("invert"));

    assert.ok(detailHtml.includes("cad-strip-black cad-navy-surface text-white"));
    assert.equal(detailHtml.includes("Reporter Contact"), false);
    assert.equal(detailHtml.includes(">Coordinate<"), false);
    assert.equal(detailHtml.includes("Teks Otentik Pelapor"), false);
    assert.equal(detailHtml.includes("Non-Binding"), false);
    assert.equal(detailHtml.includes("cad-hitl-dispatch-box"), false);
    assert.equal(detailHtml.includes("Penugasan &amp; HITL"), false);
    const auditSectionStart = detailHtml.indexOf('aria-label="Tabel Log Activity"');
    const auditSectionHtml = detailHtml.slice(auditSectionStart, detailHtml.indexOf("</table>", auditSectionStart) + 8);
    assert.ok(auditSectionHtml.includes('<thead class="cad-navy-surface text-white">'));
    assert.equal(auditSectionHtml.includes("border-r"), false);
    assert.equal(auditSectionHtml.includes("cad-row-dark-hover"), false);
    assert.ok(detailHtml.includes("Specify the time, minimum requirement is year"));
    assert.ok(detailHtml.includes("account-toggle-header flex items-center justify-between px-3.5 py-2 cursor-pointer select-none cad-navy-surface text-white"));
  });

  it("keeps all modified CAD JS files within <= 350 LOC cohesion ceiling and registers new CSS classes in web/styles.css", () => {
    const css = fs.readFileSync(path.join(ROOT, "web/styles.css"), "utf8");
    for (const cls of [".cad-strip-black", ".cad-badge-pending", ".cad-badge-fallback", ".cad-badge-dark-pill", ".cad-row-dark-hover:hover", ".cad-icon-btn-dark:hover"]) {
      assert.ok(css.includes(cls), `Missing ${cls} in web/styles.css`);
    }
    const edited = [
      "web/src/core/icons.js",
      "web/src/cad/cad_formatters.js",
      "web/src/cad/triage/cad_incident_mapper.js",
      "web/src/cad/shell/cad_workspace_views.js",
      "web/src/cad/shell/cad_workspace_controller.js",
      "web/src/cad/cad_cards.js",
      "web/src/cad/cad_shell.js",
      "web/src/cad/cad_map.js",
      "web/src/cad/cad_event_bindings.js",
      "web/src/cad/bindings/cad_inline_editors.js",
      "web/src/cad/calls/cad_voice_call.js",
      "web/src/cad/bindings/cad_moderation_bindings.js",
      "web/src/cad/cad_detail_panel.js",
      "web/src/cad/detail/cad_detail_sections.js",
      "web/src/cad/triage/cad_hitl_panel.js",
      "web/src/cad/triage/cad_hitl_actions.js",
      "web/src/cad/audit/cad_audit_formatter.js",
      "web/src/cad/cad_audit_triage.js",
      "web/src/cad/moderation/moderation_party_card.js",
      "web/src/cad/moderation/account_moderation_view.js",
      "web/src/cad/moderation/moderation_bindings.js",
      "web/src/cad/cards/cad_inline_forms.js",
      "web/src/cad/cards/cad_reporter_profile_card.js",
      "web/src/cad/bindings/cad_reporter_delete_action.js",
      "web/src/cad/bindings/cad_reporter_profile_bindings.js",
      "web/src/cad/triage/dbscan_cluster_view.js",
      "web/src/cad/security/audit_explorer_view.js",
      "web/src/cad/map/cad_map_controls.js",
      "web/src/cad/map/cad_map_markers.js",
      "web/src/cad/socket/cad_ws_router.js",
    ];
    for (const rel of edited) {
      const loc = fs.readFileSync(path.join(ROOT, rel), "utf8").split(/\r?\n/).length;
      assert.ok(loc <= 350, `${rel} exceeded 350 LOC cohesion ceiling (${loc})`);
    }
    assert.ok(css.includes("#admin-leaflet-map.leaflet-container"));
    assert.ok(css.includes(".cad-header-bar"));
    assert.ok(css.includes(".cad-header-brand"));
    assert.ok(css.includes(".cad-map-pin-icon"));
    assert.ok(css.includes("background-color: #f1f5f9 !important"));
    assert.ok(css.includes(".admin-workspace-grid"));
    assert.ok(css.includes(".cad-queue-count-box"));
    assert.ok(css.includes(".cad-queue-count-num"));
    assert.ok(css.includes(".cad-btn-purge-trash:focus-visible"));
    assert.ok(css.includes(".cad-ticket-slide-stage"));
    assert.ok(css.includes(".cad-ticket-slide-track"));
    assert.ok(css.includes(".cad-reporter-navy-band"));
    assert.ok(css.includes(".cad-reporter-white-band"));
    assert.ok(css.includes(".cad-3d-circle-btn"));
    assert.ok(css.includes(".cad-profile-blur-overlay"));
    assert.ok(css.includes(".cad-del-prompt-text"));
    assert.ok(css.includes(".cad-del-prompt-name"));
    assert.ok(css.includes(".cad-del-choice-yes"));
    assert.ok(css.includes(".cad-del-choice-no"));
    assert.ok(css.includes(".cad-ticket-fade-slide-left"));
    assert.ok(css.includes(".cad-card-fade-slide-right"));
    assert.ok(css.includes(".cad-mod-circle-btn"));
    assert.ok(css.includes(".cad-mod-envelope-btn"));
  });

  it("caps left queue dropdown list at 15 tickets and renders clean Pelapor, Category, Submission, and Airtime cells", () => {
    const ctx = loadCadVm([
      "web/src/cad/cad_formatters.js",
      "web/src/cad/triage/cad_incident_mapper.js",
      "web/src/cad/cards/cad_inline_forms.js",
      "web/src/cad/cards/cad_reporter_profile_card.js",
      "web/src/cad/bindings/cad_reporter_delete_action.js",
      "web/src/cad/bindings/cad_reporter_profile_bindings.js",
      "web/src/cad/triage/dbscan_cluster_view.js",
      "web/src/cad/cad_cards.js",
      "web/src/cad/shell/cad_workspace_views.js",
    ]);

    const many = Array.from({ length: 30 }, (_, idx) => ({
      id: `INC-${idx + 1}`,
      title: `Insiden ${idx + 1}`,
      reporterName: idx === 0 ? "Rahmat Hidayat · reporter" : `Pelapor ${idx + 1}`,
      urgencySource: "reporter",
      category: idx === 0 ? "accident" : "other",
      aiCategory: "accident",
      aiConfidence: 0.87,
      urgency: "P2",
      locationName: "Tikungan Tanah Baru",
      createdAt: "2026-11-19T03:30:00+00:00",
      tzOffsetMinutes: 420,
      submissionDisplay: idx === 0 ? "19 November 2026, 10:30" : null,
      status: "broadcast",
      stageTimestamps: { broadcast: "2026-11-19T03:30:00+00:00" },
    }));

    const cappedHtml = ctx.renderQueueColumn(many, many[0], many);
    const renderedCards = (cappedHtml.match(/class="ticket-card /g) || []).length;
    assert.equal(renderedCards, 15);
    assert.equal(/\d+\s*(?:\/\s*\d+\s*)?tiket/i.test(cappedHtml), false);

    const offListSelectedHtml = ctx.renderQueueColumn(many, many[25], many);
    assert.equal((offListSelectedHtml.match(/class="ticket-card /g) || []).length, 15);
    assert.ok(offListSelectedHtml.includes('data-id="INC-26"'));

    const mapped = ctx.CadIncidentMapper.normalizeIncidentFromApi({
      id: "KEC-19",
      title: "Senggolan Motor Ringan",
      reporter_name: "Rahmat Hidayat",
      category: "accident",
      ai_category: "accident",
      ai_confidence: 0.87,
      urgency: "P2",
      status: "broadcast",
      created_at: "2026-11-19T03:30:00+00:00",
      submission_display: "19 November 2026, 10:30",
      tz_offset_minutes: 420,
      reporter_phone_masked: "+62 811•••••••",
      stage_timestamps: { broadcast: "2026-11-19T03:30:00+00:00" },
    });
    const detailTable = ctx.renderTicketDropdownTable(mapped, false, false, false, [mapped]);

    assert.ok(detailTable.includes(">Rahmat Hidayat</span>"));
    assert.ok(detailTable.includes("btn-toggle-reporter-profile"));
    assert.equal(/Rahmat Hidayat\s*[·.]\s*reporter/i.test(detailTable), false);
    assert.ok(detailTable.includes(">Accident</td>"));
    assert.equal(detailTable.includes("(Laya:"), false);
    assert.ok(detailTable.includes(">19 November 2026, 10:30</td>"));
    assert.equal(ctx.formatSubmissionDateTime({ createdAt: "2026-11-19T03:30:00+00:00", tzOffsetMinutes: 420 }), "19 November 2026, 10:30");

    const locIdx = detailTable.indexOf(">Lokasi</td>");
    const subIdx = detailTable.indexOf(">Submission</td>");
    const locRow = detailTable.slice(locIdx, subIdx);
    assert.ok(locRow.includes("btn-locate-incident-map"));
    assert.ok(locRow.includes('data-icon="MapPin"'));

    const statusIdx = detailTable.indexOf(">Status</td>");
    const airtimeIdx = detailTable.indexOf(">Airtime</td>");
    assert.ok(statusIdx !== -1 && airtimeIdx > statusIdx);
    const statusRow = detailTable.slice(statusIdx, airtimeIdx);
    assert.ok(statusRow.includes('btn-toggle-edit-status'));
    assert.ok(statusRow.includes('data-icon="Pencil"'));
    assert.equal(statusRow.includes('data-icon="Recycle"'), false);
    const tableOnly = detailTable.slice(detailTable.indexOf('cad-table-pane'));
    assert.equal(tableOnly.includes(">Contact</td>"), false);
    assert.equal(tableOnly.includes("btn-call-reporter"), false);
    assert.equal(/Clock|clock/i.test(tableOnly.slice(tableOnly.indexOf(">Airtime<"))), false);

    assert.equal(ctx.formatMaskedReporterPhone("+628111234567"), "+62 811•••••••");
    assert.equal(ctx.formatMaskedReporterPhone("08111234567"), "+62 811•••••••");
    assert.equal(ctx.sanitizeDialablePhone("+62 811-1234-567"), "+628111234567");
    assert.equal(ctx.sanitizeDialablePhone("+62 811••••"), null);
    assert.equal(ctx.sanitizeDialablePhone("0812-XXXX"), null);

    const leakedTable = ctx.renderTicketDropdownTable({ ...mapped, reporterPhoneMasked: null, reporterPhone: "+628119876543" }, false, false, false, [mapped]);
    assert.equal(leakedTable.includes("+62 811•••••••"), false);
    assert.equal(leakedTable.includes("9876543"), false);

    assert.equal(ctx.formatAirtimeDuration("2026-11-19T03:30:00Z", Date.parse("2026-11-19T04:35:09Z")), "00:01:05:09");
    assert.equal(ctx.formatAirtimeDuration("2026-11-19T03:30:00Z", Date.parse("2026-11-21T04:35:09Z")), "02:01:05:09");
    assert.equal(ctx.formatAirtimeDuration("2026-11-19T03:30:00Z", Date.parse("2026-11-19T03:29:50Z")), "00:00:00:00");
    assert.equal(ctx.formatAirtimeDuration("2026-11-19T03:30:00Z", Date.parse("2026-11-20T06:00:48Z")), "01:02:30:48");
    assert.equal(ctx.formatCategoryLabel("sos"), "SOS");
    assert.equal(ctx.formatCategoryLabel("accident"), "Accident");
  });

  it("redirects Leaflet map on Lokasi pin click and runs audited In-App WebRTC Voice & Video Call flow via Commenmin", async () => {
    const flyCalls = [];
    const toasts = [];
    const sentSignals = [];
    const mapEl = { scrollIntoView: () => {} };
    const ctx = loadCadVm(
      [
        "web/src/cad/cad_formatters.js",
        "web/src/cad/map/cad_map_markers.js",
        "web/src/cad/map/cad_map_overlays.js",
        "web/src/cad/cad_map.js",
        "web/src/cad/calls/cad_call_media.js",
        "web/src/cad/calls/cad_call_ui.js",
        "web/src/cad/calls/cad_voice_call.js",
        "web/src/cad/bindings/cad_moderation_bindings.js",
      ],
      {
        setTimeout, clearTimeout, setInterval, clearInterval, Promise,
        selectedIncidentId: "INC-1",
        activeCartesianIncidentId: "INC-1",
        expandedTicketIds: new Set(["INC-1", "INC-2"]),
        markersLayer: { clearLayers() {} },
        clusterLayer: { clearLayers() {} },
        cartesianLayer: { clearLayers() {} },
        routeLayer: { clearLayers() {} },
        adminMap: {
          dragging: { enable() {} },
          scrollWheelZoom: { enable() {} },
          invalidateSize() {},
          getZoom: () => 14,
          flyTo: (coords, zoom, opts) => flyCalls.push({ coords, zoom, opts }),
        },
        document: {
          getElementById: (id) => (id === "admin-leaflet-map" ? mapEl : null),
          querySelectorAll: () => [],
        },
        showToast: (msg, kind) => toasts.push({ msg, kind }),
        ApiBridge: {
          fetchReporterProfile: async (id) => (
            id === "INC-2"
              ? { incident_id: id, user_id: "usr_rep_2", display_name: "Wahib Josh", is_call_blocked: false }
              : { incident_id: id, user_id: "", error: true }
          ),
          sendCallSignal: async (incId, uid, body) => { sentSignals.push({ incId, uid, body }); return { delivered: true }; },
          clearCallSignals: async () => ({ cleared: true }),
        },
        render: () => {},
      },
    );
    ctx.eventBus = {
      getIncident: (id) => ({
        "INC-2": { id: "INC-2", lat: -6.3704, lng: 106.8341, reporterRef: "usr_rep_2", reporterName: "Wahib Josh", isCallBlocked: false },
        "INC-NOTARGET": { id: "INC-NOTARGET", lat: -6.36, lng: 106.82, isCallBlocked: false },
        "INC-BLK": { id: "INC-BLK", lat: -6.36, lng: 106.82, isCallBlocked: true },
      })[id] || null,
    };

    ctx.focusIncidentOnMap("INC-2");
    assert.equal(ctx.selectedIncidentId, "INC-2");
    assert.equal(ctx.activeCartesianIncidentId, null);
    assert.deepEqual(JSON.parse(JSON.stringify(flyCalls[0])), { coords: [-6.3704, 106.8341], zoom: 16, opts: { duration: 0.5 } });

    const callVoice = await ctx.handleCadReporterCall("INC-2", "voice");
    assert.equal(callVoice.status, "launched");
    assert.equal(callVoice.mode, "in_app_voice");
    assert.equal(callVoice.callerName, "Commenmin");
    assert.equal(callVoice.targetUserId, "usr_rep_2");

    // Anti-double-assignment guard: calling the same user again while active is rejected until ended.
    const dupVideo = await ctx.handleCadReporterCall("INC-2", "video");
    assert.equal(dupVideo.status, "alreadyCalling");
    await ctx.CadVoiceCall.endAdminCall(null);

    const callVideo = await ctx.handleCadReporterCall("INC-2", "video");
    assert.equal(callVideo.status, "launched");
    assert.equal(callVideo.mode, "in_app_video");
    assert.equal(callVideo.callerName, "Commenmin");
    assert.ok(sentSignals.some((s) => s.uid === "usr_rep_2" && s.body.signalType === "offer" && s.body.mediaType === "voice"));
    assert.ok(sentSignals.some((s) => s.uid === "usr_rep_2" && s.body.signalType === "offer" && s.body.mediaType === "video"));
    await ctx.CadVoiceCall.endAdminCall(null);

    const callMissing = await ctx.handleCadReporterCall("INC-NOTARGET", "voice");
    assert.equal(callMissing.status, "missingTarget");
    assert.ok(toasts.some((t) => t.msg === "Akun tujuan panggilan in-app tidak ditemukan."));

    const callBlocked = await ctx.handleCadReporterCall("INC-BLK", "voice");
    assert.equal(callBlocked, null);
  });

  it("highlights DBSCAN candidate ticket rows with thin orange without extra font elements and preserves publish-time priority explanation", () => {
    const css = fs.readFileSync(path.join(ROOT, "web/styles.css"), "utf8");
    assert.ok(css.includes(".cad-ticket-dbscan"));
    assert.ok(css.includes("#fff3e6"));
    assert.ok(css.includes(".cad-ticket-dbscan-selected"));
    assert.ok(css.includes(".text-red-400"));

    const ctx = loadCadVm([
      "web/src/cad/cad_formatters.js",
      "web/src/cad/cards/cad_inline_forms.js",
      "web/src/cad/cards/cad_reporter_profile_card.js",
      "web/src/cad/bindings/cad_reporter_delete_action.js",
      "web/src/cad/bindings/cad_reporter_profile_bindings.js",
      "web/src/cad/triage/dbscan_cluster_view.js",
      "web/src/cad/cad_cards.js",
    ]);

    const incEarly = {
      id: "KEC-1902",
      title: "Senggolan Motor Ringan",
      category: "accident",
      urgency: "P2",
      triageStatus: "completed",
      status: "broadcast",
      clusterId: "CLS-20261119-TEST",
      createdAt: "2026-11-19T02:14:00+00:00",
      locationName: "Jl. Margonda Raya",
      clusterMeta: { primary_incident_id: "KEC-1902", ordered_peer_ids: ["KEC-1902", "KEC-1903"], eps_meters: 150, window_minutes: 30 },
    };
    const incDup = { ...incEarly, id: "KEC-1903", createdAt: "2026-11-19T02:25:00+00:00" };
    const incStandalone = { ...incEarly, id: "LAI-1904", clusterId: null, clusterMeta: null, urgency: "P4" };

    const orangeCard = ctx.renderTicketCard(incDup, false, false, false, false, false, [incEarly, incDup, incStandalone]);
    assert.ok(orangeCard.includes("cad-ticket-dbscan text-gray-900"));
    assert.ok(orangeCard.includes('data-cad-surface="admin-queue"'));
    assert.ok(orangeCard.includes('data-cad-dbscan-state="clustered"'));
    assert.ok(orangeCard.includes('data-cad-dbscan-cluster="CLS-20261119-TEST"'));
    assert.ok(orangeCard.includes('data-cad-dbscan-priority="duplicate"'));
    assert.equal(orangeCard.includes("DUPLIKAT"), false);
    assert.equal(orangeCard.includes("DBSCAN"), false);

    const selectedOrangeCard = ctx.renderTicketCard(incEarly, true, true, false, false, false, [incEarly, incDup, incStandalone]);
    assert.ok(selectedOrangeCard.includes("cad-navy-surface text-white cad-ticket-dbscan-selected"));
    assert.ok(selectedOrangeCard.includes('data-cad-dbscan-priority="primary"'));
    assert.ok(selectedOrangeCard.includes('<span class="font-bold text-red-400">DBSCAN</span>'));

    const whiteCard = ctx.renderTicketCard(incStandalone, false, false, false, false, false, [incEarly, incDup, incStandalone]);
    assert.ok(whiteCard.includes("bg-white hover:bg-gray-50"));
    assert.ok(whiteCard.includes('data-cad-surface="admin-queue"'));
    assert.ok(whiteCard.includes('data-cad-dbscan-state="singleton"'));
    assert.ok(whiteCard.includes('data-cad-dbscan-priority="none"'));
    assert.equal(whiteCard.includes("cad-ticket-dbscan"), false);

    const explanation = ctx.DbscanClusterView.getDbscanExplanation(incDup, [incEarly, incDup]);
    assert.ok(explanation.includes("Prioritas duplikasi (publish terawal):"));
    assert.ok(explanation.includes("KEC1902"));

    assert.equal(ctx.isLevelMatching("P1", "emergency"), true);
    assert.equal(ctx.isLevelMatching("P4", "unknown"), false);
    assert.equal(ctx.formatSubmissionDateTime({ createdAt: "2026-11-19 03:30:00", tzOffsetMinutes: 420 }), "19 November 2026, 10:30");
  });

  it("propagates WS cluster_updated and incident.updated payloads and opens ticket on map focus", () => {
    const mapper = require(path.join(ROOT, "web/src/cad/triage/cad_incident_mapper.js"));
    const wsRouter = require(path.join(ROOT, "web/src/cad/socket/cad_ws_router.js"));
    const baseA = mapper.normalizeIncidentFromApi({ id: "WS-A", title: "A", reporter_name: "Andi", category: "fire", urgency: "P1", status: "broadcast", created_at: "2026-11-19T03:00:00Z", latitude: -6.36, longitude: 106.82 });
    const baseB = mapper.normalizeIncidentFromApi({ id: "WS-B", title: "B", reporter_name: "Budi", category: "fire", urgency: "P1", status: "broadcast", created_at: "2026-11-19T03:05:00Z", latitude: -6.3601, longitude: 106.8201 });
    let store = [baseA, baseB];
    const emitted = [];
    const bus = {
      getIncidents: () => store,
      getIncident: (id) => store.find((i) => i.id === id) || null,
      replaceIncidents: (next) => { store = next; },
      emit: (ev, data) => emitted.push([ev, data.id]),
    };
    let rendered = 0;
    const okCluster = wsRouter.routeWsMessage(
      { type: "incident.cluster_updated", cluster_id: "CLS-LIVE-1", cluster_meta: { primary_incident_id: "WS-A", priority_by: "publish_time" }, incident_ids: ["WS-A", "WS-B"] },
      { bus, mapper, renderFn: () => { rendered += 1; } },
    );
    assert.equal(okCluster, true);
    assert.equal(rendered, 1);
    assert.equal(bus.getIncident("WS-A").clusterId, "CLS-LIVE-1");
    assert.equal(bus.getIncident("WS-B").clusterMeta.primary_incident_id, "WS-A");

    const okUpdate = wsRouter.routeWsMessage(
      {
        type: "incident.updated",
        incident: { id: "WS-B", deduplicated_into: "WS-A", reporter_phone_masked: "+62 811••••••", stage_timestamps: { broadcast: "2026-11-19T03:06:00Z" } },
      },
      { bus, mapper, renderFn: () => { rendered += 1; } },
    );
    assert.equal(okUpdate, true);
    assert.equal(rendered, 2);
    assert.equal(bus.getIncident("WS-B").deduplicatedInto, "WS-A");
    assert.equal(bus.getIncident("WS-B").reporterPhoneMasked, "+62 811••••••");
    assert.equal(bus.getIncident("WS-B").broadcastAt, "2026-11-19T03:06:00Z");

    const flew = [];
    const mapCtx = loadCadVm(["web/src/cad/cad_map.js"], {
      L: null,
      adminMap: { flyTo: (coords, z) => flew.push([coords, z]), getZoom: () => 15, invalidateSize: () => {} },
      markersById: new Map(),
      selectedIncidentId: null,
      render: () => {},
      eventBus: { getIncident: (id) => (id === "WS-A" ? { id: "WS-A", lat: -6.36, lng: 106.82 } : null) },
    });
    mapCtx.expandedTicketIds.clear();
    mapCtx.focusIncidentOnMap("WS-A");
    assert.equal(mapCtx.expandedTicketIds.has("WS-A"), true);
    assert.equal(flew.length, 1);
  });

  it("applies Picture 1-5 polish: dash contact fallback, crisp icons, pure-black Commensys header, no queue counter, and minimal pin-only map", () => {
    const ctx = loadCadVm([
      "web/src/core/icons.js",
      "web/src/cad/cad_formatters.js",
      "web/src/cad/cards/cad_inline_forms.js",
      "web/src/cad/cards/cad_reporter_profile_card.js",
      "web/src/cad/bindings/cad_reporter_delete_action.js",
      "web/src/cad/bindings/cad_reporter_profile_bindings.js",
      "web/src/cad/triage/dbscan_cluster_view.js",
      "web/src/cad/cad_cards.js",
      "web/src/cad/shell/cad_workspace_views.js",
      "web/src/cad/map/cad_map_controls.js",
    ]);

    assert.equal(ctx.formatMaskedReporterPhone(null), "-");
    assert.equal(ctx.formatMaskedReporterPhone(""), "-");
    const emptyContactTable = ctx.renderTicketDropdownTable({
      id: "CON-1",
      title: "Laporan Tes",
      reporterName: "Budi",
      category: "other",
      urgency: "P4",
      locationName: "Depok",
      createdAt: "2026-11-19T03:30:00Z",
      status: "broadcast",
    }, false, false, false, []);
    assert.equal(emptyContactTable.includes("Tidak tercantum"), false);
    assert.equal(emptyContactTable.includes(">Contact</td>"), false);
    assert.equal(emptyContactTable.includes("cad-airtime-value"), true);
    assert.equal(emptyContactTable.slice(emptyContactTable.indexOf(">Airtime<")).includes("font-mono"), false);

    assert.ok(ctx.iconSvg("MapPin").includes("M20 10c0 6"));
    assert.ok(ctx.iconSvg("Phone").includes("M22 16.92"));
    assert.ok(ctx.iconSvg("MapPinFilled").includes('fill="currentColor"'));
    assert.equal(emptyContactTable.includes('<circle cx="12" cy="12" r="10"/>'), false);

    const header = ctx.renderHeaderRibbon("Admin C.");
    assert.ok(header.includes("background-color: #102A54"));
    assert.ok(header.includes("cad-navy-surface"));
    assert.ok(header.includes(">Commensys<"));
    assert.ok(header.includes("font-weight: 400") || header.includes("font-normal"));
    assert.equal(header.includes("font-bold"), false);
    assert.equal(header.includes("<img"), false);
    assert.equal(header.includes("Admin C."), false);
    assert.equal(header.includes("SISTEM LIVE"), false);
    assert.equal(header.includes("Incident Dispatch"), false);

    const mapSrc = fs.readFileSync(path.join(ROOT, "web/src/cad/cad_map.js"), "utf8");
    assert.ok(mapSrc.includes("zoomControl: false"));

    const addedControls = [];
    const flyCalls = [];
    const createdNodes = [];
    const fakeBtn = {
      type: "", title: "", innerHTML: "", style: {}, attrs: {},
      setAttribute(k, v) { this.attrs[k] = v; },
      onclick: null,
    };
    const fakeL = {
      control: (opts) => ({
        opts,
        onAdd: null,
        addTo(m) {
          const el = this.onAdd(m);
          addedControls.push({ position: opts.position, el });
          return this;
        },
      }),
      DomUtil: {
        create: (tag, cls) => {
          createdNodes.push({ tag, cls });
          return fakeBtn;
        },
      },
      DomEvent: { disableClickPropagation() {} },
    };
    ctx.L = fakeL;
    ctx.attachAdminMapControls({ flyTo: (coords, z, opts) => flyCalls.push([coords, z, opts]) }, { id: "P1", lat: -6.36, lng: 106.82 }, []);
    assert.equal(addedControls.length, 1);
    assert.equal(addedControls[0].position, "topright");
    assert.equal(createdNodes.some((n) => n.cls === "admin-map-coord-pill" || n.cls === "admin-map-legend"), false);
    assert.equal(fakeBtn.innerHTML.includes("Pusatkan Peta"), false);
    assert.ok(fakeBtn.innerHTML.includes('fill="currentColor"'));
    assert.equal(fakeBtn.style.backgroundColor, "transparent");
    fakeBtn.onclick({ stopPropagation() {} });
    assert.equal(flyCalls.length, 1);
  });

  it("locks desktop shell without bottom cream excess, restricts scroll to queue & detail panels, and aligns map markers with Flutter Map Page without glow or popups", () => {
    const css = fs.readFileSync(path.join(ROOT, "web/styles.css"), "utf8");
    const shellSrc = fs.readFileSync(path.join(ROOT, "web/src/cad/cad_shell.js"), "utf8");
    assert.ok(shellSrc.includes('id="cad-map-column"') && shellSrc.includes("overflow-hidden"));
    assert.equal(shellSrc.includes("min-h-[640px]"), false);
    assert.equal(shellSrc.slice(shellSrc.indexOf('id="cad-map-column"'), shellSrc.indexOf('id="cad-detail-column"')).includes("renderSecurityAndTopologyPanel"), false);
    assert.equal(shellSrc.includes("renderSecurityAndTopologyPanel"), false);
    assert.ok(css.includes("height: 100dvh;"));
    assert.ok(css.includes("#cad-queue-column,\n  #cad-map-column {\n    overflow: hidden !important;\n  }") || css.includes("#cad-queue-column,\r\n  #cad-map-column {\r\n    overflow: hidden !important;\r\n  }"));

    const boundEvents = [];
    let tooltipBound = false;
    let circleCalled = false;
    const markerCtx = loadCadVm([
      "web/src/core/sanitize.js",
      "web/src/cad/map/cad_map_markers.js",
    ], {
      L: {
        divIcon: (cfg) => cfg,
        circle: () => { circleCalled = true; return { addTo() { return this; } }; },
        marker: () => ({
          addTo() { return this; },
          on(ev, fn) { boundEvents.push([ev, fn]); return this; },
          bindTooltip() { tooltipBound = true; return this; },
        }),
      },
    });
    assert.equal(markerCtx.resolveMapPageMarkerColor({ urgency: "P1", status: "broadcast" }), "#DC2626");
    assert.equal(markerCtx.resolveMapPageMarkerColor({ urgency: "P2", status: "broadcast" }), "#C94A0A");
    assert.equal(markerCtx.resolveMapPageMarkerColor({ urgency: "P3", status: "broadcast" }), "#16A34A");
    assert.equal(markerCtx.resolveMapPageMarkerColor({ urgency: "P4", status: "broadcast" }), "#64748B");
    assert.equal(markerCtx.resolveMapPageMarkerColor({ urgency: "P1", status: "resolved" }), "#14532D");

    const icon = markerCtx.createMarkerIcon({ id: "M-1", urgency: "P1", status: "broadcast", reporterName: "Rani" }, true);
    assert.equal(icon.html.includes("drop-shadow"), false);
    assert.equal(icon.html.includes("radar-ping"), false);
    assert.equal(icon.html.includes("pin-under-circle"), false);
    assert.ok(icon.html.includes("cad-pin-avatar"));
    assert.ok(icon.html.includes("background-color:#DC2626"));

    let selectedClicks = 0;
    markerCtx.renderSingleMarker({}, { id: "M-1", lat: -6.36, lng: 106.82, urgency: "P1", status: "broadcast", reporterName: "Rani" }, true, () => { selectedClicks += 1; });
    assert.equal(tooltipBound, false);
    assert.equal(circleCalled, false);
    const clickHandler = boundEvents.find(([ev]) => ev === "click")?.[1];
    assert.equal(typeof clickHandler, "function");
    clickHandler();
    assert.equal(selectedClicks, 1);
  });

  it("renders frameless Voice Note player, copyable CAD text, login prompt when unauthenticated, and bold/italic Laya markdown", () => {
    const css = fs.readFileSync(path.join(ROOT, "web/styles.css"), "utf8");
    const shellSrc = fs.readFileSync(path.join(ROOT, "web/src/cad/cad_shell.js"), "utf8");
    assert.ok(shellSrc.includes("select-text"));
    assert.equal(shellSrc.includes("select-none"), false);
    assert.ok(css.includes("user-select: text !important;"));

    const secCtx = loadCadVm([
      "web/src/core/security/session_store.js",
      "web/src/core/security/auth_client.js",
      "web/src/core/security.js",
      "web/src/core/sanitize.js",
    ], {
      sessionStorage: {
        getItem: () => JSON.stringify({ token: "jwt-adm-99", user: { username: "admin", role: "admin" } }),
        setItem: () => {},
      },
      localStorage: { getItem: () => "", setItem: () => {} },
      document: { cookie: "" },
      navigator: { userAgent: "NodeTest", language: "id-ID", platform: "Win32" },
    });
    assert.equal(secCtx.CommensysSecurity.getToken(), "jwt-adm-99");
    assert.equal(secCtx.authorizeMediaUrl("/api/media/pic99"), "/api/media/pic99?token=jwt-adm-99");

    const authedCtx = loadCadVm([
      "web/src/core/icons.js",
      "web/src/core/sanitize.js",
      "web/src/cad/detail/cad_detail_sections.js",
      "web/src/cad/cad_detail_panel.js",
    ], {
      authorizeMediaUrl: secCtx.authorizeMediaUrl,
      CommensysSecurity: { getToken: () => "jwt-adm-99", getSessionState: () => ({ authenticated: true }) },
    });
    const voiceHtml = authedCtx.renderVoiceNoteSection({
      id: "MT-1",
      isVoiceNote: true,
      voiceUrl: "/api/media/06e752964d0e4c4f9102c3a054898c1d",
      voiceDuration: "00:06",
    });
    assert.equal(voiceHtml.includes("Rekaman suara diunggah"), false);
    assert.ok(voiceHtml.includes("btn-cad-voice-toggle"));
    assert.ok(voiceHtml.includes("cad-voice-scrubber"));
    assert.ok(voiceHtml.includes("cad-voice-waveform-track"));
    assert.ok(voiceHtml.includes('data-voice-bars="48"'));
    assert.ok(voiceHtml.includes("cad-voice-bar"));
    assert.ok(voiceHtml.includes("data-fallback-dur=\"00:06\""));
    assert.ok(voiceHtml.includes('src="/api/media/06e752964d0e4c4f9102c3a054898c1d?token=jwt-adm-99"'));
    assert.ok(voiceHtml.includes('style="display: none;"'));
    const photoHtml = authedCtx.renderPhotoSection({
      id: "MT-1",
      title: "Monyet Tumbang",
      photoUrl: "/api/media/d25ec70878474499ac2a90c526b189a0",
    });
    assert.ok(photoHtml.includes('<img src="/api/media/d25ec70878474499ac2a90c526b189a0?token=jwt-adm-99"'));

    const cliAuthCtx = loadCadVm([
      "web/src/core/icons.js",
      "web/src/cad/detail/cad_detail_sections.js",
      "web/src/cad/cad_detail_panel.js",
    ], {
      CommensysSecurity: { getToken: () => "", getSessionState: () => ({ authenticated: false }) },
    });
    const cliPhotoHtml = cliAuthCtx.renderPhotoSection({ title: "Monyet Tumbang", photoUrl: "/api/media/pic" });
    const cliVoiceHtml = cliAuthCtx.renderVoiceNoteSection({ isVoiceNote: true, voiceUrl: "/api/media/aud", voiceDuration: "00:06" });
    assert.ok(cliPhotoHtml.includes('<img src="/api/media/pic"'));
    assert.equal(cliPhotoHtml.includes("btn-cad-open-login"), false);
    assert.ok(cliVoiceHtml.includes('src="/api/media/aud"'));
    assert.equal(cliVoiceHtml.includes("btn-cad-open-login"), false);
    const modalSrc = fs.readFileSync(path.join(ROOT, "web/src/cad/audit/cad_triage_modal.js"), "utf8");
    assert.equal(modalSrc.includes("Masuk Admin CAD"), false);
    assert.equal(modalSrc.includes("renderAdminLoginModal"), false);
    assert.ok(css.includes(".cad-navy-surface {\n  background-color: #102A54;") || css.includes(".cad-navy-surface {\r\n  background-color: #102A54;"));

    const mdHtml = authedCtx.renderModelScoreSection({
      triageStatus: "fallback",
      aiConfidence: 0.65,
      aiModelVersion: "heuristic-v2",
      aiRationale: "**Fallback Heuristik**: kecocokan kata kunci lokal mengarah ke kategori *medical*. <script>alert(1)</script>",
    });
    assert.ok(mdHtml.includes('<strong class="font-bold text-gray-900">Fallback Heuristik</strong>'));
    assert.ok(mdHtml.includes('<em class="italic">medical</em>'));
    assert.equal(mdHtml.includes("<script>"), false);
    assert.ok(mdHtml.includes("&lt;script&gt;"));

    const clockNode = { textContent: "", attrs: { "data-fallback-dur": "00:06" }, getAttribute(k) { return this.attrs[k]; } };
    const scrubNode = { value: "0", oninput: null };
    const btnNode = { attrs: {}, innerHTML: "", setAttribute(k, v) { this.attrs[k] = v; }, onclick: null };
    const audioNode = { paused: false, ended: false, duration: Number.POSITIVE_INFINITY, currentTime: 2, listeners: {}, addEventListener(e, fn) { this.listeners[e] = fn; } };
    const rowNode = {
      querySelector(sel) {
        if (sel === ".btn-cad-voice-toggle") return btnNode;
        if (sel === ".cad-voice-audio") return audioNode;
        if (sel === ".cad-voice-scrubber") return scrubNode;
        if (sel === ".cad-voice-clock") return clockNode;
        return null;
      },
    };
    const bindCtx = loadCadVm([
      "web/src/core/icons.js",
      "web/src/cad/cad_event_bindings.js",
    ], {
      bindQueueEvents: () => {},
      bindInlineLevelEvents: () => {},
      bindInlineStatusEvents: () => {},
      bindInlineDbscanEvents: () => {},
      bindPresenceHoverEvents: () => {},
      bindCoordinateEvents: () => {},
      bindReportedAccountEvents: () => {},
      bindContactUnmaskEvents: () => {},
      document: {
        getElementById: () => null,
        querySelectorAll: (sel) => (sel === ".cad-voice-inline-row" ? [rowNode] : []),
      },
    });
    bindCtx.bindVoicePlayerEvents();
    audioNode.listeners.loadedmetadata();
    assert.equal(clockNode.textContent, "00:02");
    assert.equal(scrubNode.value, "33");
    scrubNode.value = "50";
    scrubNode.oninput();
    assert.equal(clockNode.textContent, "00:03");
    assert.equal(audioNode.currentTime, 3);
    const numDurVoice = authedCtx.renderVoiceNoteSection({
      id: "MT-2",
      isVoiceNote: true,
      voiceUrl: "/api/media/abc",
      voiceDuration: "7",
    });
    assert.ok(numDurVoice.includes(">00:07<"));
    assert.ok(numDurVoice.includes('data-fallback-dur="00:07"'));
    assert.equal(numDurVoice.includes(" / "), false);
    const mediaHtml = authedCtx.renderPhotoSection({
      id: "MT-3",
      title: "Multi Media",
      mediaItems: [
        { kind: "photo", url: "/api/media/p1", file_name: "foto.jpg" },
        { kind: "video", url: "/api/media/v1", file_name: "video.mp4", duration_s: 12 },
      ],
    });
    assert.ok(mediaHtml.includes('class="cad-media-thumb-btn is-photo"'));
    assert.ok(mediaHtml.includes('class="cad-media-thumb-btn is-video"'));
    assert.ok(mediaHtml.includes("00:12"));
    assert.equal(mediaHtml.includes("btn-delete-media"), false);
    const lbCtx = loadCadVm(["web/src/core/sanitize.js", "web/src/cad/detail/cad_media_lightbox.js"]);
    assert.equal(lbCtx.CadMediaLightbox.formatCadMediaClock(7), "00:07");
    assert.equal(lbCtx.CadMediaLightbox.parseCadDurationSeconds("7"), 7);
    assert.equal(lbCtx.CadMediaLightbox.parseCadDurationSeconds("0:14"), 14);
  });

  it("renames Audit Trail to Log Activity and renders aligned flat Search + Export CSV / JSON toolbar", () => {
    const ctx = loadCadVm([
      "web/src/core/sanitize.js",
      "web/src/cad/security/audit_explorer_view.js",
      "web/src/cad/security/security_events.js",
      "web/src/cad/security/security_graph_view.js",
      "web/src/cad/security/rate_limit_monitor.js",
      "web/src/cad/cad_security_graph.js",
      "web/src/cad/cad_audit_triage.js",
    ], {
      CommensysSecurity: { secureFetch: async () => ({ ok: true, status: 200, json: async () => ({}) }) },
    });
    const html = ctx.renderAuditTrail([
      { seq: 1, time: "14.24.39", actor: "User", action: "STATUS_MANUAL", incident_id: "LAI5378WA" },
    ]);
    assert.ok(html.includes(">Log Activity</h4>"));
    assert.equal(html.includes("Audit Trail"), false);
    assert.equal(html.includes("Semua Aktor"), false);
    assert.equal(html.includes("Semua Sumber"), false);
    assert.equal(html.includes("Mode Lokal / Live Filter"), false);
    assert.equal(html.includes("btn-audit-query"), false);
    assert.ok(html.includes('placeholder="Ketik kata kunci aktivitas..."'));
    assert.ok(html.includes('id="btn-audit-export-csv"'));
    assert.ok(html.includes('id="btn-audit-export-json"'));

    const appSrc = fs.readFileSync(path.join(ROOT, "web/app.js"), "utf8");
    const bootIdx = appSrc.indexOf("async function bootstrapAdmin");
    const tokIdx = appSrc.indexOf("if (window.CommensysSecurity?.getToken?.())", bootIdx);
    const repIdx = appSrc.indexOf("fetchReportedAccounts?.();", bootIdx);
    assert.ok(bootIdx !== -1 && repIdx > bootIdx && repIdx < tokIdx);
  });

  it("renders clean Aktif/Arsip pills, large white count box with reduced-motion fallback, and inline red TrashCan purge", async () => {
    const numEl = { textContent: "99" };
    const boxEl = { attrs: {}, setAttribute(k, v) { this.attrs[k] = v; } };
    const btnEl = {
      dataset: { id: "INC-P1" },
      disabled: false,
      onclick: null,
      getAttribute(k) { return k === "data-id" ? "INC-P1" : null; },
    };
    const queueCtx = loadCadVm([
      "web/src/core/icons.js",
      "web/src/cad/cad_formatters.js",
      "web/src/cad/queue/cad_queue_controller.js",
      "web/src/cad/shell/cad_workspace_views.js",
      "web/src/cad/shell/cad_workspace_controller.js",
      "web/src/cad/cards/cad_inline_forms.js",
      "web/src/cad/bindings/cad_inline_editors.js",
    ], {
      activeStatusFilter: "active",
      activeLevelFilter: "all",
      matchMedia: () => ({ matches: true }),
      renderTicketCard: () => "<div></div>",
      document: {
        getElementById: (id) => (id === "cad-queue-count-value" ? numEl : id === "cad-queue-count-box" ? boxEl : null),
        querySelectorAll: (sel) => (sel === ".btn-toggle-purge-event" ? [btnEl] : []),
      },
    });

    const sample = [
      { id: "INC-A1", status: "broadcast", urgency: "P1", title: "Api" },
      { id: "INC-A2", status: "acknowledged", urgency: "P4", title: "Lampu" },
      { id: "INC-R1", status: "resolved", urgency: "P4", title: "Selesai" },
    ];
    const activeAll = queueCtx.CadQueueController.filterIncidents(sample, { statusFilter: "active", levelFilter: "all" });
    const archiveAll = queueCtx.CadQueueController.filterIncidents(sample, { statusFilter: "archive", levelFilter: "all" });
    const archiveHtml = (() => {
      queueCtx.activeStatusFilter = "archive";
      return queueCtx.renderQueueColumn(archiveAll, null, sample);
    })();
    assert.equal(activeAll.length, 2);
    assert.equal(archiveAll.length, 1);
    assert.ok(archiveHtml.includes(">Aktif</button>"));
    assert.ok(archiveHtml.includes(">Arsip</button>"));
    assert.ok(archiveHtml.includes('id="cad-queue-count-box"'));
    assert.ok(archiveHtml.includes('aria-label="Jumlah laporan: 1 Tickets"'));
    assert.ok(archiveHtml.includes("justify-start"));
    assert.ok(archiveHtml.includes(">Tickets</span>"));
    assert.ok(archiveHtml.includes('id="cad-queue-count-value"'));
    assert.ok(archiveHtml.includes("Plus_Jakarta_Sans"));
    assert.ok(archiveHtml.includes(">1<"));
    assert.equal(archiveHtml.includes("Arsip (1)"), false);

    // Count animation immediately lands on final value under prefers-reduced-motion: reduce
    queueCtx._syncQueueCountAnimation(7);
    assert.equal(numEl.textContent, "7");

    // Purge Event row: no vertical divider (border-r), no "Hapus Permanen", crisp red TrashCan, immediate purge
    const rowHtml = queueCtx.renderInlinePurgeRow({ id: "INC-P1" }, false);
    assert.equal(rowHtml.includes("Hapus Permanen"), false);
    assert.equal(rowHtml.includes("border-r"), false);
    assert.ok(rowHtml.includes("#dc2626"));
    assert.ok(rowHtml.includes('fill="#ffffff"'));
    assert.ok(rowHtml.includes("btn-toggle-purge-event"));

    const purgeCalls = [];
    let renders = 0;
    queueCtx.editingPurgeTicketIds = new Set(["INC-P1"]);
    queueCtx.expandedTicketIds = new Set(["INC-P1"]);
    queueCtx.selectedIncidentId = "INC-P1";
    queueCtx.CadHitlActions = { purge: async (id, reason) => { purgeCalls.push({ id, reason }); return { ok: true }; } };
    queueCtx.bindInlinePurgeEvents({ render: () => { renders += 1; } });
    await btnEl.onclick({ stopPropagation() {}, preventDefault() {} });
    assert.deepEqual(purgeCalls, [{ id: "INC-P1", reason: "" }]);
    assert.equal(queueCtx.editingPurgeTicketIds.has("INC-P1"), false);
    assert.equal(queueCtx.expandedTicketIds.has("INC-P1"), false);
    assert.equal(queueCtx.selectedIncidentId, null);
    assert.equal(renders, 1);
  });

  it("renders Pelapor Man Icon slide drawer with 1:3 Navy/White profile card, Smartphone+Video Call icons, Blur Yes/No TrashCan & Moderation '-' reset", async () => {
    const toggleBtn = { dataset: { id: "INC-RP1" }, onclick: null, getAttribute: (k) => (k === "data-id" ? "INC-RP1" : null) };
    const closeBtn = { dataset: { id: "INC-RP1" }, onclick: null, focused: false, focus() { this.focused = true; }, getAttribute: (k) => (k === "data-id" ? "INC-RP1" : null) };
    const callBtn = { dataset: { id: "INC-RP1", callMode: "voice" }, disabled: false, onclick: null, getAttribute: (k) => (k === "data-id" ? "INC-RP1" : k === "data-call-mode" ? "voice" : null) };
    const videoCallBtn = { dataset: { id: "INC-RP1", callMode: "video" }, disabled: false, onclick: null, getAttribute: (k) => (k === "data-id" ? "INC-RP1" : k === "data-call-mode" ? "video" : null) };
    const callTextBtn = { dataset: { id: "INC-RP1" }, disabled: false, onclick: null, getAttribute: (k) => (k === "data-id" ? "INC-RP1" : null) };
    const delBtn = { dataset: { id: "INC-RP1", userId: "usr_wahib" }, disabled: false, onclick: null, getAttribute: (k) => (k === "data-id" ? "INC-RP1" : k === "data-user-id" ? "usr_wahib" : null) };
    const yesBtn = { dataset: { id: "INC-RP1", userId: "usr_wahib" }, disabled: false, onclick: null, getAttribute: (k) => (k === "data-id" ? "INC-RP1" : k === "data-user-id" ? "usr_wahib" : null) };
    const noBtn = { dataset: { id: "INC-RP1" }, disabled: false, onclick: null, focus() {}, getAttribute: (k) => (k === "data-id" ? "INC-RP1" : null) };
    const cardClasses = new Set();
    const cardEl = { classList: { add: (c) => cardClasses.add(c) }, getAnimations: () => [] };
    const paneEl = {
      innerHTML: "",
      contains: () => true,
      querySelector: (s) => (s.includes("btn-close") ? closeBtn : s.includes("btn-cancel") ? noBtn : s.includes("btn-confirm") ? yesBtn : s.includes("btn-profile-delete-user") ? delBtn : null),
      querySelectorAll: (s) => {
        if (s === ".btn-close-reporter-profile") return [closeBtn];
        if (s === ".btn-profile-call-reporter") return [callBtn];
        if (s === ".btn-profile-video-call-reporter") return [videoCallBtn];
        if (s === ".btn-profile-call-text") return [callTextBtn];
        if (s === ".btn-profile-delete-user") return [delBtn];
        if (s === ".btn-cancel-delete-user") return [noBtn];
        if (s === ".btn-confirm-delete-user") return [yesBtn];
        return [];
      },
    };
    const stageClasses = new Set();
    const stageEl = {
      classList: { add: (c) => stageClasses.add(c) },
      setAttribute(k, v) { this[k] = v; },
      getAttribute(k) { return k === "data-ticket-id" ? "INC-RP1" : k === "data-slide-dir" ? "open" : null; },
      querySelector: () => ({ getAnimations: () => [] }),
    };
    const apiCalls = [];
    let currentIncidents = [
      { id: "INC-RP1", title: "Kabel Putus", reporterName: "Wahib Josh", reporterRef: "usr_wahib", urgency: "P1", status: "broadcast" },
      { id: "INC-RP-ARCH", title: "Arsip Lama", reporterName: "Wahib Josh", reporterRef: "usr_wahib", urgency: "P4", status: "resolved" },
    ];
    const overlayHtmlSnapshots = [];
    let resolveDelete;
    const deleteGate = new Promise((r) => { resolveDelete = r; });
    const ctx = loadCadVm([
      "web/src/core/icons.js",
      "web/src/core/sanitize.js",
      "web/src/cad/cad_formatters.js",
      "web/src/cad/cards/cad_inline_forms.js",
      "web/src/cad/cards/cad_reporter_profile_card.js",
      "web/src/cad/cad_cards.js",
      "web/src/cad/bindings/cad_reporter_delete_action.js",
      "web/src/cad/bindings/cad_reporter_profile_bindings.js",
      "web/src/cad/cad_account_moderation.js",
      "web/src/cad/moderation/moderation_party_card.js",
      "web/src/cad/moderation/account_moderation_view.js",
    ], {
      reporterProfileTicketIds: new Set(),
      reporterProfileCache: new Map(),
      reporterProfileDeleteState: new Map(),
      expandedTicketIds: new Set(["INC-RP1"]),
      selectedIncidentId: "INC-RP1",
      eventBus: {
        getIncidents: () => currentIncidents,
        replaceIncidents: (next) => { currentIncidents = next; },
        getIncident: (id) => currentIncidents.find((i) => i.id === id) || null,
        logAudit: () => {},
      },
      ApiBridge: {
        fetchReporterProfile: async (id) => {
          apiCalls.push({ op: "profile", id });
          return {
            incident_id: id, user_id: "usr_wahib", display_name: "Wahib Josh", email: "wahib@commensys.local",
            joined_at: "2026-11-20T09:00:00Z", request_ticket_count: 5, volunteering_done_count: 2,
            is_online: true, reporter_phone: "+628123456789", user_exists: true, can_delete_user: true,
          };
        },
        deleteUser: async (uid, force) => {
          overlayHtmlSnapshots.push(paneEl.innerHTML);
          apiCalls.push({ op: "delete", uid, force });
          await deleteGate;
          return { status: "user_deleted", user_id: uid, purged_incident_ids: ["INC-RP1", "INC-RP-ARCH"] };
        },
      },
      handleCadReporterCall: async (id, mode = "voice") => { apiCalls.push({ op: "call", id, mode }); },
      hydrateIncidentsFromApi: async () => { apiCalls.push({ op: "hydrate" }); },
      CadTelemetryBridge: {
        fetchTelemetry: async () => { apiCalls.push({ op: "telemetry" }); },
        fetchReportedAccounts: async () => { apiCalls.push({ op: "reported" }); },
      },
      showToast: () => {},
      render: () => {},
      document: {
        activeElement: closeBtn,
        querySelector: (s) => {
          if (s.includes(".ticket-card")) return cardEl;
          if (s.includes("cad-reporter-pane")) return paneEl;
          if (s.includes("btn-close-reporter-profile")) return closeBtn;
          if (s.includes("btn-toggle-reporter-profile")) return toggleBtn;
          return null;
        },
        querySelectorAll: (s) => {
          if (s === ".btn-toggle-reporter-profile") return [toggleBtn];
          if (s === ".btn-close-reporter-profile") return [closeBtn];
          if (s === ".btn-profile-call-reporter") return [callBtn];
          if (s === ".btn-profile-video-call-reporter") return [videoCallBtn];
          if (s === ".btn-profile-call-text") return [callTextBtn];
          if (s === ".btn-profile-delete-user") return [delBtn];
          if (s === ".btn-cancel-delete-user") return [noBtn];
          if (s === ".btn-confirm-delete-user") return [yesBtn];
          if (s.includes(".cad-ticket-slide-stage")) return [stageEl];
          return [];
        },
      },
    });

    const inc = currentIncidents[0];
    const tableClosed = ctx.renderTicketDropdownTable(inc, false, false, false, [inc], false);
    assert.ok(tableClosed.includes("btn-toggle-reporter-profile"));
    assert.equal(tableClosed.slice(tableClosed.indexOf("cad-table-pane")).includes(">Contact</td>"), false);

    ctx.bindReporterProfileEvents();
    toggleBtn.onclick({ preventDefault() {}, stopPropagation() {} });
    await new Promise((r) => setTimeout(r, 0));
    assert.equal(ctx.reporterProfileTicketIds.has("INC-RP1"), true);
    assert.equal(paneEl.innerHTML.includes("btn-profile-call-text"), false);
    assert.equal(paneEl.innerHTML.includes("+628123456789"), false);
    assert.equal(paneEl.innerHTML.includes(">Contact<"), false);
    assert.equal(paneEl.innerHTML.includes("..."), false);
    assert.ok(paneEl.innerHTML.includes("cad-reporter-avatar-circle"));
    assert.ok(paneEl.innerHTML.includes("cad-reporter-kv-grid"));
    assert.ok(paneEl.innerHTML.includes("cad-profile-flat-action btn-profile-call-reporter"));
    assert.ok(paneEl.innerHTML.includes('data-call-mode="voice"'));
    assert.ok(paneEl.innerHTML.includes("cad-profile-flat-action btn-profile-video-call-reporter"));
    assert.ok(paneEl.innerHTML.includes('data-call-mode="video"'));
    assert.ok(paneEl.innerHTML.includes("cad-profile-flat-action btn-profile-delete-user"));

    await callBtn.onclick({ preventDefault() {}, stopPropagation() {} });
    await videoCallBtn.onclick({ preventDefault() {}, stopPropagation() {} });

    // Tapping TrashCan opens frosted blur prompt ("Delete user <name> account?" Yes / No) without deleting yet
    delBtn.onclick({ preventDefault() {}, stopPropagation() {} });
    assert.equal(apiCalls.filter((x) => x.op === "delete").length, 0);
    assert.ok(paneEl.innerHTML.includes("cad-profile-blur-overlay"));
    assert.ok(paneEl.innerHTML.includes('data-state="confirm"'));
    assert.ok(paneEl.innerHTML.includes("Delete user"));
    assert.ok(paneEl.innerHTML.includes("Wahib Josh"));
    assert.ok(paneEl.innerHTML.includes(">Yes<"));
    assert.ok(paneEl.innerHTML.includes(">No<"));

    // Tapping No dismisses prompt cleanly; tapping TrashCan -> Yes enters semi-blur buffer then fades/purges cards
    noBtn.onclick({ preventDefault() {}, stopPropagation() {} });
    assert.equal(paneEl.innerHTML.includes('data-state="confirm"'), false);

    delBtn.onclick({ preventDefault() {}, stopPropagation() {} });
    const delPromise = yesBtn.onclick({ preventDefault() {}, stopPropagation() {} });
    assert.ok(overlayHtmlSnapshots[0].includes('data-state="deleting"'));
    assert.ok(overlayHtmlSnapshots[0].includes("Menghapus akun..."));
    resolveDelete();
    await delPromise;

    assert.deepEqual(apiCalls.map((x) => x.op), ["profile", "call", "call", "delete", "hydrate", "telemetry", "reported"]);
    assert.deepEqual(apiCalls.filter((x) => x.op === "call").map((x) => x.mode), ["voice", "video"]);
    assert.ok(cardClasses.has("cad-ticket-fade-slide-left"));
    assert.equal(currentIncidents.length, 0);
    assert.equal(ctx.reporterProfileTicketIds.has("INC-RP1"), false);

    // Moderation view shows default avatar & '-' across all records when reported account is deleted
    const modRow = ctx.normalizeReportedAccountRow({
      id: "RA-DEL-1",
      status: "Resolved",
      reason: "Akun dibersihkan",
      target_user: { deleted: true, reportedReason: "Akun dibersihkan" },
      reporter_user: { deleted: false, username: "admin", id: "usr_adm", joinedIn: "2026-01-01", reportedCount: 0, respondedCount: 1 },
    });
    const modHtml = ctx.AccountModerationView.renderReportedAccountCard(modRow, true);
    const reportedSection = modHtml.slice(0, modHtml.indexOf(">Reporter<"));
    assert.equal(modRow.reportedUser.reportedCount, "-");
    assert.equal(reportedSection.includes("Tidak tercantum"), false);
    assert.ok(reportedSection.includes(">-</span>"));
    assert.ok(reportedSection.includes("Reported Accu."));
    assert.ok(reportedSection.includes("justify-start"));
    assert.ok(reportedSection.includes('background-color:#94a3b8'));
  });

  it("enforces year-required Log Activity prompt, bold abbreviated date + red time formats, month/day filters, AD<device> ID, and verbal forensic copy", () => {
    const ctx = loadCadVm([
      "web/src/core/sanitize.js",
      "web/src/cad/security/audit_explorer_view.js",
      "web/src/cad/audit/cad_audit_formatter.js",
      "web/src/cad/cad_audit_triage.js",
    ]);
    const auditView = ctx.CommensysTopologyParts.auditView;
    const state = {
      nowProvider: () => new Date(2026, 10, 21, 19, 0, 0),
      auditFilters: { q: "", actor: "ALL", source: "all", limit: 200, year: "", month: "", day: "" },
    };
    ctx.CommensysTopology = {
      state,
      renderAuditDateSelects: () => auditView.renderAuditDateSelects(state),
      filterLocalAuditLogs: (items) => auditView.filterLocalAuditLogs(state, items),
    };
    ctx.renderAuditDateSelects = () => auditView.renderAuditDateSelects(state);
    const formatExpectedHms = (iso) => {
      const d = new Date(iso);
      const p2 = (n) => String(n).padStart(2, "0");
      return `${p2(d.getHours())}:${p2(d.getMinutes())}:${p2(d.getSeconds())}`;
    };
    const logs = [
      {
        seq: 1, at: "2026-11-16T06:30:45Z", actor: "usr_adm_1", device_id: "AD7DD274FD0C",
        action: "admin_purge", incident_id: "INC-DEV-1",
        detail: { event_title: "Pohon Tumbang", reporter_name: "Wahib Josh" },
      },
      {
        seq: 2, at: "2026-11-16T06:31:10Z", actor: "usr_adm_1", device_id: "AD0011223344",
        action: "correct", incident_id: "INC-DEV-2",
        detail: { event_title: "Banjir Simpang UI", urgency: "P4" },
      },
      {
        seq: 3, at: "2026-11-16T06:31:20Z", actor: "usr_adm_1", device_id: "AD0011223344",
        action: "status_adjust", incident_id: "INC-DEV-2",
        detail: { event_title: "Banjir Simpang UI", status: "resolved", reporter_name: "Siti Aminah" },
      },
      {
        seq: 4, at: "2026-11-16T06:31:30Z", actor: "usr_adm_1", device_id: "AD0011223344",
        action: "admin_call_user", incident_id: "INC-DEV-2",
        detail: { target_display_name: "Wahib <script>Josh</script>" },
      },
      {
        seq: 5, at: "2026-11-20T06:31:40Z", actor: "usr_adm_1", device_id: "AD0011223344",
        action: "managed_user_deleted", incident_id: "SYSTEM-ADMIN",
        detail: { target_display_name: "Wahib Josh", target_email: "wahib.josh.long.address@commensys-example.id" },
      },
    ];

    // 1. No year selected -> keep table container visible with gray Arial guidance text and NO log rows
    const emptyHtml = ctx.renderAuditTrail(logs);
    assert.ok(emptyHtml.includes(">Waktu</th>"));
    assert.ok(emptyHtml.includes(">ID</th>"));
    assert.ok(emptyHtml.includes(">Keterangan</th>"));
    assert.equal(emptyHtml.includes(">Aktor</th>"), false);
    assert.equal(emptyHtml.includes("font-mono"), false);
    assert.equal(emptyHtml.includes("tabular-nums"), false);
    assert.equal(emptyHtml.includes("border-r"), false);
    assert.equal(emptyHtml.includes("cad-row-dark-hover"), false);
    assert.ok(emptyHtml.includes('<thead class="cad-navy-surface text-white">'));
    assert.ok(emptyHtml.includes("Specify the time, minimum requirement is year"));
    assert.ok(emptyHtml.includes("font-family: Arial, sans-serif; color: #6B7280;"));
    assert.equal(emptyHtml.includes("AD7DD274FD0C"), false);
    assert.equal(emptyHtml.includes("bg-white hover:bg-gray-50"), false);

    // Verify back-to-front date cascade (Tahun -> Bulan -> Tanggal), transparent blend & dropdown arrow always visible
    assert.ok(emptyHtml.includes('id="select-audit-day" aria-label="Pilih Tanggal Audit" class="cad-audit-date-select" disabled'));
    assert.ok(emptyHtml.includes('id="select-audit-month" aria-label="Pilih Bulan Audit" class="cad-audit-date-select" disabled'));
    assert.ok(emptyHtml.includes('id="select-audit-year" aria-label="Pilih Tahun Audit" class="cad-audit-date-select"'));

    const stylesCss = fs.readFileSync(path.join(ROOT, "web/styles.css"), "utf8");
    const dateRule = stylesCss.slice(stylesCss.indexOf(".cad-audit-date-select {"), stylesCss.indexOf(".cad-reporter-avatar-circle {"));
    assert.ok(dateRule.includes("background-color: transparent"));
    assert.equal(dateRule.includes("background-image: none"), false);
    const avatarRule = stylesCss.slice(stylesCss.indexOf(".cad-reporter-avatar-circle {"), stylesCss.indexOf(".cad-reporter-kv-grid {"));
    assert.ok(avatarRule.includes("aspect-ratio: 1 / 1"));
    assert.ok(avatarRule.includes("border-radius: 9999px"));

    // 2. Year only selected -> abbreviated 3-letter month + day bold, ", YYYY" normal, HH:MM:SS red
    state.auditFilters.year = "2026";
    const afterYearHtml = auditView.renderAuditDateSelects(state);
    assert.ok(afterYearHtml.includes('id="select-audit-year" aria-label="Pilih Tahun Audit" class="cad-audit-date-select has-value"'));
    assert.equal(afterYearHtml.includes('id="select-audit-month" aria-label="Pilih Bulan Audit" class="cad-audit-date-select" disabled'), false);
    assert.ok(afterYearHtml.includes('id="select-audit-day" aria-label="Pilih Tanggal Audit" class="cad-audit-date-select" disabled'));
    assert.equal(afterYearHtml.includes(">Oktober<"), false);
    assert.ok(afterYearHtml.includes(">November<"));

    const yearOnlyHtml = ctx.renderAuditTrail(logs);
    assert.ok(yearOnlyHtml.includes("cad-audit-scroll-bounds"));
    assert.ok(yearOnlyHtml.includes("cad-audit-table"));
    assert.ok(yearOnlyHtml.includes('<tr class="cad-audit-row bg-white hover:bg-gray-50 transition-colors">'));
    const auditScrollRule = stylesCss.slice(stylesCss.indexOf(".cad-audit-scroll-bounds {"), stylesCss.indexOf(".cad-reporter-avatar-circle {"));
    assert.ok(auditScrollRule.includes("max-height: 274px"));
    assert.ok(auditScrollRule.includes("scrollbar-width: none"));
    assert.ok(auditScrollRule.includes("::-webkit-scrollbar"));
    assert.ok(auditScrollRule.includes("position: sticky"));
    assert.ok(auditScrollRule.includes("rgba(15, 23, 42, 0.12)"));
    assert.ok(yearOnlyHtml.includes('font-[\'Arial\',sans-serif] font-normal text-xs text-gray-900 whitespace-nowrap" style="font-family: Arial, sans-serif;"'));
    assert.ok(yearOnlyHtml.includes('font-[\'Arial\',sans-serif] font-normal text-xs text-[#111827]'));
    assert.ok(yearOnlyHtml.includes("AD7DD274FD0C"));
    assert.ok(yearOnlyHtml.includes("AD0011223344"));
    const hms1 = formatExpectedHms("2026-11-16T06:30:45Z");
    const hms5 = formatExpectedHms("2026-11-20T06:31:40Z");
    assert.ok(yearOnlyHtml.includes(`<strong style="font-weight:700;color:#111827">Nov 16</strong>, 2026 <span style="color:#DC2626">${hms1}</span>`));
    assert.ok(yearOnlyHtml.includes(`<strong style="font-weight:700;color:#111827">Nov 20</strong>, 2026 <span style="color:#DC2626">${hms5}</span>`));
    assert.ok(yearOnlyHtml.includes('Menghapus Event <strong style="font-weight:700;color:#111827">Pohon Tumbang</strong> oleh <strong style="font-weight:700;color:#DC2626">Wahib Josh</strong>'));
    assert.ok(yearOnlyHtml.includes('Mengubah triase Event <strong style="font-weight:700;color:#111827">Banjir Simpang UI</strong> menjadi <strong style="font-weight:700;color:#15803D">Normal</strong>'));
    assert.ok(yearOnlyHtml.includes('Mengubah status Event <strong style="font-weight:700;color:#111827">Banjir Simpang UI</strong> menjadi <strong style="font-weight:700;color:#1D4ED8">Finished</strong> oleh <strong style="font-weight:700;color:#DC2626">Siti Aminah</strong>'));
    assert.ok(yearOnlyHtml.includes('Melakukan Call terhadap user <strong style="font-weight:700;color:#DC2626">Wahib &lt;script&gt;Josh&lt;/script&gt;</strong>'));
    assert.equal(yearOnlyHtml.includes("<script>Josh"), false);
    assert.ok(yearOnlyHtml.includes('Menghapus akun user <strong style="font-weight:700;color:#DC2626">Wahib Josh</strong> dengan <em style="font-style:italic">email</em> <strong style="font-weight:700;color:#111827">wahib.josh.long.address@commensys-example.id</strong>'));

    // 3. Year + Month selected -> strictly filters to selected month and keeps abbreviated bold date + red time
    state.nowProvider = () => new Date(2026, 11, 21, 19, 0, 0);
    const logsMultiMonth = [
      ...logs,
      {
        seq: 6, at: "2026-12-05T08:15:30Z", actor: "usr_adm_1", device_id: "AD7DD274FD0C",
        action: "admin_purge", incident_id: "INC-DEV-6",
        detail: { event_title: "Kebakaran Desember", reporter_name: "Budi Santoso" },
      },
    ];
    state.auditFilters.month = "";
    const yearMultiMonthHtml = ctx.renderAuditTrail(logsMultiMonth);
    assert.ok(yearMultiMonthHtml.includes("Kebakaran Desember"));
    assert.ok(yearMultiMonthHtml.includes('<strong style="font-weight:700;color:#111827">Des 5</strong>, 2026 <span style="color:#DC2626">'));

    state.nowProvider = () => new Date(2026, 10, 21, 19, 0, 0);
    state.auditFilters.month = "11";
    const afterMonthHtml = auditView.renderAuditDateSelects(state);
    assert.ok(afterMonthHtml.includes('id="select-audit-month" aria-label="Pilih Bulan Audit" class="cad-audit-date-select has-value"'));
    assert.equal(afterMonthHtml.includes('id="select-audit-day" aria-label="Pilih Tanggal Audit" class="cad-audit-date-select" disabled'), false);
    assert.ok(afterMonthHtml.includes('>21</option>'));
    assert.equal(afterMonthHtml.includes('>22</option>'), false);

    state.nowProvider = () => new Date(2026, 11, 21, 19, 0, 0);
    const monthFilteredHtml = ctx.renderAuditTrail(logsMultiMonth);
    assert.equal(monthFilteredHtml.includes("Kebakaran Desember"), false);
    assert.ok(monthFilteredHtml.includes(`<strong style="font-weight:700;color:#111827">Nov 16</strong>, 2026 <span style="color:#DC2626">${hms1}</span>`));

    // 4. Year + Month + Day selected -> strictly filters to day 16 and displays ONLY red HH:MM:SS in Waktu column
    state.nowProvider = () => new Date(2026, 10, 21, 19, 0, 0);
    state.auditFilters.day = "16";
    const afterDayHtml = auditView.renderAuditDateSelects(state);
    assert.ok(afterDayHtml.includes('id="select-audit-day" aria-label="Pilih Tanggal Audit" class="cad-audit-date-select has-value"'));
    const filteredOn16 = auditView.filterLocalAuditLogs(state, logs);
    assert.equal(filteredOn16.length, 4);
    assert.equal(auditView.buildAuditExportFilename(state, "csv"), "Log_Commensys_16_November_2026.csv");
    assert.equal(auditView.buildAuditExportFilename(state, "json"), "Log_Commensys_16_November_2026.json");

    const dayOnlyHtml = ctx.renderAuditTrail(logsMultiMonth);
    const dayTbody = dayOnlyHtml.slice(dayOnlyHtml.indexOf("<tbody"), dayOnlyHtml.indexOf("</tbody>"));
    assert.ok(dayTbody.includes(`<span style="color:#DC2626">${hms1}</span>`));
    assert.equal(dayTbody.includes("Nov 16"), false);
    assert.equal(dayTbody.includes(", 2026"), false);
    assert.equal(dayTbody.includes("wahib.josh.long.address@commensys-example.id"), false);
  });

  it("initializes CAD workspace controller render() without ReferenceError", () => {
    const noop = () => {};
    const makeEl = () => ({ innerHTML: "", dataset: {}, classList: { add: noop, remove: noop, toggle: noop }, focus: noop });
    const ctx = loadCadVm([
      "web/src/core/sanitize.js",
      "web/src/cad/security/audit_explorer_view.js",
      "web/src/cad/audit/cad_audit_formatter.js",
      "web/src/cad/cad_audit_triage.js",
      "web/src/cad/shell/cad_workspace_controller.js",
    ], {
      renderAuditDateSelects: () => "",
      renderAuditExplorerControls: () => "",
      renderHeaderRibbon: () => "",
      renderQueueColumn: () => "",
      getDetailColumnHtml: (_sel, logs) => ctx.renderAuditTrail(logs),
      renderTriageModal: () => "",
      renderInitialShell: (data) => { ctx.__renderedData = data; ctx.__detailHtml = ctx.renderAuditTrail(data.auditLogs); },
      updateAdminMapMarkers: noop,
      bindEvents: noop,
      formatShortName: (n) => String(n || ""),
      CadQueueController: { filterIncidents: (list) => list, handleQueueKeyDown: noop },
      CommensysTopology: { state: { auditFilters: { q: "", actor: "ALL", source: "all", limit: 200, year: "", month: "", day: "" } } },
      document: { activeElement: null, getElementById: () => makeEl(), querySelectorAll: () => [] },
      addEventListener: noop,
      removeEventListener: noop,
      setInterval: () => ({ unref: noop }),
      clearInterval: noop,
      eventBus: {
        getIncidents: () => [{ id: "INC-1", lat: -6.35, lng: 106.83 }],
        getAuditLogs: () => [{ seq: 1, at: "2026-11-21T03:04:40Z", actor: "usr_adm_1", action: "admin_purge", detail: {} }],
        getOperator: () => ({ name: "Operator" }),
      },
    });
    assert.doesNotThrow(() => ctx.initAdminWorkspace(makeEl()));
    assert.equal(ctx.__renderedData.auditLogs.length, 1);
    assert.ok(ctx.__detailHtml.includes("Specify the time, minimum requirement is year"));
    ctx.CommensysTopology.state.auditFilters.year = "2026";
    assert.doesNotThrow(() => ctx.__commencysRenderAdmin());
    assert.ok(ctx.__detailHtml.includes('<strong style="font-weight:700;color:#111827">Nov 21</strong>, 2026 <span style="color:#DC2626">'));
  });
});
