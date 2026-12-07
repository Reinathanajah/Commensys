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

test("Direct Message renders dimmed & untappable below Broadcast Message with Chat icon on all 4 CAD Account Boxes", () => {
  const shellPy = fs.readFileSync(path.join(ROOT, "backend/app/admin/dynamic_shell.py"), "utf8");
  const entryMjs = fs.readFileSync(path.join(ROOT, "tools/admin_cli/dynamic_entry.mjs"), "utf8");
  const css = fs.readFileSync(path.join(ROOT, "web/styles.css"), "utf8");

  for (const src of [
    "/src/cad/users/cad_direct_message_view.js",
    "/src/cad/users/cad_direct_message_bindings.js",
  ]) {
    assert.ok(shellPy.includes(`"${src}"`), `Missing ${src} in dynamic_shell.py`);
    assert.ok(entryMjs.includes(`"${src}"`), `Missing ${src} in dynamic_entry.mjs`);
    const loc = fs.readFileSync(path.join(ROOT, "web", src), "utf8").split(/\r?\n/).length;
    assert.ok(loc <= 350, `${src} exceeded 350 LOC (${loc})`);
  }
  assert.ok(css.includes(".cad-dm-section.is-inactive") && css.includes("pointer-events: none;"));
  assert.ok(css.includes(".cad-dm-header-to") && css.includes("font-family: Arial, Helvetica, sans-serif;"));

  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/core/icons.js",
    "web/src/cad/shell/cad_state.js",
    "web/src/cad/users/cad_find_user_view.js",
    "web/src/cad/users/cad_broadcast_message_view.js",
    "web/src/cad/users/cad_direct_message_view.js",
    "web/src/cad/cards/cad_reporter_profile_card.js",
    "web/src/cad/cards/cad_ticket_volunteers_section.js",
    "web/src/cad/moderation/moderation_party_card.js",
    "web/src/cad/cad_shell.js",
  ], {
    eventBus: { getReportedAccounts: () => [] },
    renderReportedAccountCard: () => "",
    renderDetailPanel: () => "<div>DETAIL</div>",
    renderAuditTrail: () => "<div>AUDIT</div>",
  });

  // 1. Positioned below Broadcast Message, dimmed & non-interactive by default, zero description text
  const col = ctx.getDetailColumnHtml({ id: "INC-1" }, []);
  const bcastIdx = col.indexOf("Broadcast Message");
  const dmIdx = col.indexOf("Direct Message");
  assert.ok(bcastIdx > 0 && dmIdx > bcastIdx, "Direct Message must appear below Broadcast Message");

  const inactiveHtml = ctx.renderDirectMessageSection();
  assert.ok(inactiveHtml.includes('data-active="false"'));
  assert.ok(inactiveHtml.includes("cad-dm-section is-inactive"));
  assert.ok(inactiveHtml.includes('id="input-admin-direct-message"') && inactiveHtml.includes('disabled aria-disabled="true"'));
  assert.ok(inactiveHtml.includes('id="btn-send-admin-direct-message"') && inactiveHtml.includes("is-dimmed"));
  assert.equal(inactiveHtml.includes("cad-dm-recipient-label"), false, "Header 'To :' must be hidden when inactive");
  assert.equal(inactiveHtml.includes("Pesan akan terkirim"), false, "Direct Message must not show broadcast description");

  // 2. Active state renders truncated "To : <name>..." with Log Activity header typography
  assert.equal(ctx.CadDirectMessageView.formatDirectMessageRecipientName("Ahmad Relawan"), "Ahmad Relawan");
  assert.equal(ctx.CadDirectMessageView.formatDirectMessageRecipientName("Reinathan Pratama Kusuma"), "Reinathan Pra...");
  const activeHtml = ctx.renderDirectMessageSection({
    target: { userId: "usr_1", displayName: "Reinathan Pratama Kusuma" },
    draft: "Halo warga",
  });
  assert.ok(activeHtml.includes('data-active="true"'));
  assert.ok(activeHtml.includes('id="cad-dm-recipient-label" class="cad-dm-header-to" title="To : Reinathan Pratama Kusuma">To : Reinathan Pra...</span>'));
  assert.ok(activeHtml.includes("10/500"));
  assert.equal(activeHtml.includes('id="btn-send-admin-direct-message" class="cad-broadcast-send-btn is-dimmed"'), false);

  // 3. Chat icon sits in action bar of ALL 4 Account Boxes
  const findHtml = ctx.CadFindUserView.renderFindUserProfileCard({ userId: "u1", displayName: "Sari" });
  const repHtml = ctx.renderReporterProfilePane({ id: "INC-1", reporterRef: "u2", reporterName: "Wahib" }, null, null);
  const volHtml = ctx.CadTicketVolunteersSection.renderVolunteerAccountBox("INC-1", { user_id: "u3", display_name: "Ahmad" }, null);
  const modHtml = ctx.CadModerationPartyCard.renderPartyProfileSection("Reported", { userId: "u4", displayName: "Bima" }, "REP-1", "reported", null);
  for (const [label, html] of [["FindUser", findHtml], ["Reporter", repHtml], ["TicketVolunteer", volHtml], ["ModerationParty", modHtml]]) {
    assert.ok(html.includes("btn-open-direct-message"), `Missing Chat icon in ${label} Account Box`);
    assert.ok(html.includes('fill="#1d4ed8"'), `Chat icon in ${label} must match blue icon set`);
  }
});

test("Clicking Chat icon activates Direct Message, auto-scrolls right panel, blocks whitespace, dispatches API, and resets on WS delete", async () => {
  const sentPayloads = [];
  const toasts = [];
  let sectionHtml = "";
  let focused = false;
  const col = {
    scrollTop: 0,
    scrollHeight: 1400,
    clientHeight: 600,
    isConnected: true,
    getBoundingClientRect: () => ({ top: 0, bottom: 600 }),
  };
  const countEl = { textContent: "0/500", classList: { toggle() {} } };
  const sendBtn = { disabled: true, classList: { toggle() {} }, setAttribute() {}, removeAttribute() {}, onclick: null };
  const taEl = { value: "", disabled: false, oninput: null, focus: () => { focused = true; } };
  const dmSection = {
    parentNode: col,
    get outerHTML() { return sectionHtml; },
    set outerHTML(v) { sectionHtml = v; },
    getBoundingClientRect: () => ({ top: 1100, bottom: 1320 }),
  };
  const chatBtn = {
    disabled: false,
    getAttribute: (k) => (k === "data-user-id" ? "usr_vol_ahmad" : k === "data-display-name" ? "Ahmad Relawan Panjang Sekali" : null),
    onclick: null,
  };
  const fakeDoc = {
    getElementById: (id) => ({
      "cad-detail-column": col,
      "cad-direct-message-section": dmSection,
      "input-admin-direct-message": taEl,
      "btn-send-admin-direct-message": sendBtn,
      "cad-dm-char-count": countEl,
    }[id] || null),
    querySelector: () => null,
    querySelectorAll: (sel) => (sel === ".btn-open-direct-message" ? [chatBtn] : []),
  };

  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/cad/shell/cad_state.js",
    "web/src/cad/users/cad_direct_message_view.js",
    "web/src/cad/users/cad_direct_message_bindings.js",
    "web/src/cad/socket/cad_ws_router.js",
  ], {
    document: fakeDoc,
    showToast: (m, l) => toasts.push([m, l]),
    playConfirm: () => {},
    hydrateAuditLogsFromApi: async () => {},
    ApiBridge: {
      sendAdminDirectMessage: async (body) => {
        sentPayloads.push(body);
        return { ok: true, direct_message_id: "DM-1", target_user_id: body.target_user_id };
      },
    },
  });

  ctx.bindDirectMessageEvents();
  chatBtn.onclick({ preventDefault() {}, stopPropagation() {} });
  assert.equal(ctx.adminDirectMessageTarget.userId, "usr_vol_ahmad");
  assert.ok(sectionHtml.includes('data-active="true"'));
  assert.ok(sectionHtml.includes("To : Ahmad Relawan..."));
  assert.ok(col.scrollTop > 0, "Right panel must auto-scroll down to Direct Message section");
  assert.equal(focused, true, "Direct Message textarea must receive focus after scroll");

  // Whitespace-only input MUST be blocked
  taEl.oninput({ target: { value: "   \n\t  " } });
  assert.equal(sendBtn.disabled, true);
  await sendBtn.onclick();
  assert.equal(sentPayloads.length, 0, "Whitespace-only message must never dispatch");

  // Valid message dispatches cleanly and clears draft
  taEl.oninput({ target: { value: "Mohon cek lokasi gerbang timur." } });
  assert.equal(sendBtn.disabled, false);
  await sendBtn.onclick();
  assert.equal(sentPayloads.length, 1);
  assert.deepEqual(JSON.parse(JSON.stringify(sentPayloads[0])), {
    target_user_id: "usr_vol_ahmad",
    message: "Mohon cek lokasi gerbang timur.",
  });
  assert.equal(ctx.adminDirectMessageDraft, "");
  assert.ok(toasts.some(([m]) => m.includes("Direct Message terkirim")));

  // Live WS deletion resets target back to inactive dimmed
  ctx.CadWsRouter.routeWsMessage(
    { type: "account.deleted", user_id: "usr_vol_ahmad" },
    { bus: {}, renderFn: () => {} },
  );
  assert.equal(ctx.adminDirectMessageTarget, null);
  assert.ok(sectionHtml.includes('data-active="false"'));
});
