import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import vm from "node:vm";

const ROOT = path.resolve(process.cwd());

function loadVm(relPaths, extras = {}) {
  const ctx = {
    console, setTimeout, clearTimeout,
    Date, Math, JSON, Map, Set, Array, Object, String, Number, Boolean, RegExp, Promise, URLSearchParams,
    ...extras,
  };
  ctx.window = ctx;
  ctx.globalThis = ctx;
  vm.createContext(ctx);
  for (const rel of relPaths) {
    vm.runInContext(fs.readFileSync(path.join(ROOT, rel), "utf8"), ctx, { filename: rel });
  }
  return ctx;
}

test("Ticket Volunteers white space renders on broadcasting+ tickets with Main App chips, invisible scrollbar, and identical inline Account Box", async () => {
  const css = fs.readFileSync(path.join(ROOT, "web/styles.css"), "utf8");
  const shellPy = fs.readFileSync(path.join(ROOT, "backend/app/admin/dynamic_shell.py"), "utf8");
  const entryMjs = fs.readFileSync(path.join(ROOT, "tools/admin_cli/dynamic_entry.mjs"), "utf8");

  for (const src of [
    "/src/cad/cards/cad_ticket_volunteers_section.js",
    "/src/cad/bindings/cad_ticket_volunteers_bindings.js",
  ]) {
    assert.ok(shellPy.includes(`"${src}"`), `Missing ${src} in dynamic_shell.py`);
    assert.ok(entryMjs.includes(`"${src}"`), `Missing ${src} in dynamic_entry.mjs`);
    const loc = fs.readFileSync(path.join(ROOT, "web", src), "utf8").split(/\r?\n/).length;
    assert.ok(loc <= 350, `${src} exceeds 350 LOC (${loc})`);
  }

  assert.ok(css.includes(".cad-ticket-volunteers-box") && css.includes("border-top: 1px solid #d1d5db;"));
  assert.ok(css.includes(".cad-vol-scroll-bounds") && css.includes("border: 0;") && css.includes("scrollbar-width: thin;"));
  assert.ok(css.includes(".cad-vol-chip-card") && css.includes("border-radius: 14px;"));
  assert.ok(css.includes(".cad-loc-collapsible-shell[data-collapsed=\"true\"] .cad-loc-collapse-body"));

  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/core/icons.js",
    "web/src/cad/cad_formatters.js",
    "web/src/cad/shell/cad_state.js",
    "web/src/cad/cards/cad_inline_forms.js",
    "web/src/cad/cards/cad_reporter_profile_card.js",
    "web/src/cad/cards/cad_ticket_volunteers_section.js",
    "web/src/cad/cad_cards.js",
  ]);

  const ackInc = { id: "INC-ACK", title: "Draft", status: "acknowledged", urgency: "P2", category: "facility", locationName: "Beji" };
  const bcInc = { id: "INC-BC", title: "Pohon Tumbang", status: "broadcast", urgency: "P1", category: "facility", locationName: "Margonda" };

  assert.equal(ctx.renderTicketVolunteersSection(ackInc), "", "Non-broadcast ticket must not show volunteers section yet");

  const emptyHtml = ctx.renderTicketDropdownTable(bcInc, false, false, false, [bcInc], false);
  assert.ok(emptyHtml.includes("cad-ticket-volunteers-box"));
  assert.ok(emptyHtml.includes("Volunteers"));
  assert.ok(emptyHtml.includes("Belum ada relawan yang mengambil event ini."));

  const volunteers = Array.from({ length: 8 }, (_, idx) => ({
    user_id: `usr_vol_${idx + 1}`,
    display_name: idx === 0 ? "Ahmad Relawan Siaga" : `Relawan ${idx + 1}`,
    username: `vol_${idx + 1}`,
    email: `vol${idx + 1}@commensys.id`,
    joined_at: "2026-06-12T08:00:00Z",
    avatar_color: "#1d4ed8",
    is_online: idx % 2 === 0,
    request_ticket_count: 1,
    volunteering_done_count: idx + 3,
    reported_accu: idx === 0 ? 2 : 0,
    can_delete_user: true,
  }));
  ctx.ticketParticipantsCache.set("INC-BC", { loading: false, fetchedAt: Date.now(), data: { volunteers } });

  const listHtml = ctx.renderTicketVolunteersSection(bcInc);
  assert.ok(listHtml.includes("cad-vol-scroll-bounds"));
  assert.ok(listHtml.includes("cad-vol-chip-grid"));
  assert.equal((listHtml.match(/class="cad-vol-chip-card /g) || []).length, 8);
  assert.ok(listHtml.includes("Ahmad Rel..."), "Long volunteer names must truncate identically to Main App (12-char rule)");

  ctx.selectedTicketVolunteerMap.set("INC-BC", "usr_vol_1");
  const profileHtml = ctx.renderTicketVolunteersSection(bcInc);
  assert.ok(profileHtml.includes('data-profile-open="true"'));
  assert.ok(profileHtml.includes("cad-reporter-drawer"));
  assert.ok(profileHtml.includes("Joined in 12 Juni 2026"));
  assert.ok(profileHtml.includes("vol1@commensys.id"));
  assert.ok(profileHtml.includes("Total Request"));
  assert.ok(profileHtml.includes("Total Volunteer"));
  assert.ok(profileHtml.includes("Reported Accu."));
  assert.ok(profileHtml.includes("btn-ticket-vol-call"));
  assert.ok(profileHtml.includes("btn-ticket-vol-video-call"));
  assert.ok(profileHtml.includes("btn-ticket-vol-delete"));
  assert.ok(profileHtml.includes("btn-close-ticket-volunteer-profile"));
});

test("Ticket Volunteers live hydration, chip click -> inline Account Box, call launch, and WS assignment refresh work end-to-end", async () => {
  const inc = { id: "INC-LIVE", title: "Banjir", status: "broadcast", urgency: "P1" };
  let boxHtml = "";
  const callCalls = [];
  let fetchCount = 0;

  const chipBtn = { getAttribute: (k) => (k === "data-ticket-id" ? "INC-LIVE" : k === "data-user-id" ? "usr_vol_ahmad" : null), onclick: null };
  const voiceBtn = { disabled: false, getAttribute: (k) => (k === "data-ticket-id" ? "INC-LIVE" : k === "data-user-id" ? "usr_vol_ahmad" : k === "data-call-mode" ? "voice" : null), onclick: null };
  const backBtn = { getAttribute: (k) => (k === "data-ticket-id" ? "INC-LIVE" : k === "data-user-id" ? "usr_vol_ahmad" : null), onclick: null };

  const fakeBox = {
    getAttribute: (k) => (k === "data-ticket-id" ? "INC-LIVE" : null),
    set innerHTML(v) { boxHtml = v; },
    get innerHTML() { return boxHtml; },
    querySelector: () => null,
    querySelectorAll: (sel) => {
      if (sel === ".btn-open-ticket-volunteer") return [chipBtn];
      if (sel === ".btn-ticket-vol-call") return [voiceBtn];
      if (sel === ".btn-close-ticket-volunteer-profile") return [backBtn];
      return [];
    },
  };
  const fakeDoc = {
    querySelector: (sel) => (sel.includes("INC-LIVE") ? fakeBox : null),
    querySelectorAll: (sel) => (sel.includes("cad-ticket-volunteers-box") ? [fakeBox] : fakeBox.querySelectorAll(sel)),
  };

  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/core/icons.js",
    "web/src/cad/shell/cad_state.js",
    "web/src/cad/cards/cad_ticket_volunteers_section.js",
    "web/src/cad/bindings/cad_ticket_volunteers_bindings.js",
    "web/src/cad/socket/cad_ws_router.js",
  ], {
    document: fakeDoc,
    eventBus: { getIncident: (id) => (id === "INC-LIVE" ? inc : null) },
    ApiBridge: {
      fetchIncidentParticipants: async (tid) => {
        fetchCount += 1;
        return {
          event_id: tid,
          volunteers: [{
            user_id: "usr_vol_ahmad",
            display_name: "Ahmad Relawan",
            email: "ahmad@commensys.id",
            joined_at: "2026-01-10T00:00:00Z",
            is_online: true,
            request_ticket_count: 0,
            volunteering_done_count: 5,
            reported_accu: 0,
            can_delete_user: true,
          }],
        };
      },
    },
    CadVoiceCall: {
      startAdminCall: async (args) => { callCalls.push(args); return { status: "launched" }; },
    },
  });

  ctx.expandedTicketIds.add("INC-LIVE");
  await ctx.CadTicketVolunteersBindings.refreshTicketParticipants("INC-LIVE", { force: true });
  assert.equal(fetchCount, 1);
  assert.ok(boxHtml.includes("Ahmad Rel..."));

  chipBtn.onclick({ preventDefault() {}, stopPropagation() {} });
  assert.equal(ctx.selectedTicketVolunteerMap.get("INC-LIVE"), "usr_vol_ahmad");
  assert.ok(boxHtml.includes("ahmad@commensys.id"));

  await voiceBtn.onclick({ preventDefault() {}, stopPropagation() {} });
  assert.equal(callCalls.length, 1);
  assert.equal(callCalls[0].incidentId, "INC-LIVE");
  assert.equal(callCalls[0].resolved.user_id, "usr_vol_ahmad");
  assert.equal(callCalls[0].mode, "voice");

  backBtn.onclick({ preventDefault() {}, stopPropagation() {} });
  assert.equal(ctx.selectedTicketVolunteerMap.has("INC-LIVE"), false);

  ctx.CadWsRouter.routeWsMessage(
    { type: "incident.assignment_accepted", id: "INC-LIVE", volunteer_ref: "usr_vol_2" },
    { bus: { getIncident: () => inc }, mapper: null, renderFn: () => {} },
  );
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(fetchCount, 2, "WS assignment_accepted must live-refresh expanded ticket participants");
});

test("Exclusive ticket accordion closes previously open card & Location Filter collapses smoothly via bottom arrow and laptop wheel scroll", async () => {
  const attrs = new Map();
  const wheelListeners = [];
  const fakeShell = { setAttribute: (k, v) => attrs.set(`shell:${k}`, v) };
  const fakeToggleBtn = { onclick: null, setAttribute: (k, v) => attrs.set(`btn:${k}`, v) };
  const fakeQueueCol = {
    addEventListener: (ev, fn) => { if (ev === "wheel") wheelListeners.push(fn); },
    removeEventListener: () => {},
  };
  const fakeQueueList = { scrollTop: 0, onscroll: null };
  const headers = ["INC-1", "INC-2"].map((id) => ({
    getAttribute: (k) => (k === "data-toggle-id" ? id : null),
    onclick: null,
  }));
  const collapsedKeys = [];
  const markedKeys = [];
  const fakeDoc = {
    getElementById: (id) => ({
      "cad-location-filter-shell": fakeShell,
      "btn-toggle-location-filter": fakeToggleBtn,
      "cad-queue-column": fakeQueueCol,
      "queue-list": fakeQueueList,
    }[id] || null),
    querySelectorAll: (sel) => (sel === ".ticket-toggle-header" ? headers : []),
  };

  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/cad/shell/cad_state.js",
    "web/src/cad/queue/cad_location_filter_view.js",
    "web/src/cad/queue/cad_location_spatial.js",
    "web/src/cad/queue/cad_location_filter_bindings.js",
    "web/src/cad/cad_map.js",
  ], {
    document: fakeDoc,
    CadMotion: {
      withKeyLock: async (_k, fn) => fn(),
      collapseSelector: async (sel) => { collapsedKeys.push(sel); },
      markOpen: (k) => { markedKeys.push(k); },
    },
    render: () => {},
  });

  const panelHtml = ctx.renderLocationRadiusPanel(ctx.cadLocationFilter);
  assert.ok(panelHtml.includes('id="cad-location-filter-shell"'));
  assert.ok(panelHtml.includes('id="btn-toggle-location-filter"'));
  assert.ok(panelHtml.includes('data-collapsed="false"'));

  ctx.bindLocationFilterEvents();
  assert.equal(wheelListeners.length, 1);

  // Laptop wheel scroll DOWN collapses location filter completely
  let prevented = false;
  wheelListeners[0]({
    deltaY: 40,
    deltaX: 0,
    target: { closest: (s) => (s === "#cad-location-filter-shell" ? fakeShell : null) },
    preventDefault: () => { prevented = true; },
  });
  assert.equal(ctx.cadLocationFilter.collapsed, true);
  assert.equal(attrs.get("shell:data-collapsed"), "true");
  assert.equal(attrs.get("btn:aria-expanded"), "false");
  assert.equal(prevented, true);

  // Bottom arrow click re-expands location filter
  fakeToggleBtn.onclick();
  assert.equal(ctx.cadLocationFilter.collapsed, false);
  assert.equal(attrs.get("shell:data-collapsed"), "false");
  assert.equal(attrs.get("btn:aria-expanded"), "true");

  // Exclusive accordion: open INC-1 then open INC-2 -> INC-1 must smoothly close!
  ctx.bindQueueEvents();
  await headers[0].onclick();
  assert.deepEqual([...ctx.expandedTicketIds], ["INC-1"]);
  await headers[1].onclick();
  assert.deepEqual([...ctx.expandedTicketIds], ["INC-2"]);
  assert.ok(collapsedKeys.includes('[data-acc-key="ticket:INC-1"]'), "Previous card must animate closed before opening next");
  assert.ok(markedKeys.includes("ticket:INC-2"));
});

