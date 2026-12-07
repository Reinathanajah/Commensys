import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import vm from "node:vm";

const ROOT = path.resolve(process.cwd());

function loadVm(relPaths, extras = {}) {
  const ctx = {
    console,
    setTimeout,
    clearTimeout,
    Date,
    Math,
    JSON,
    Map,
    Set,
    Array,
    Object,
    String,
    Number,
    Boolean,
    RegExp,
    Promise,
    URLSearchParams,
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

function makeUsers(count = 10) {
  return Array.from({ length: count }, (_, idx) => ({
    userId: `usr_${idx + 1}`,
    displayName: idx === 0 ? "Rani <script>x</script>" : `Warga ${String(idx + 1).padStart(2, "0")}`,
    username: `warga_${idx + 1}`,
    email: `warga${idx + 1}@commensys.test`,
    role: "reporter",
    joinedIn: "2026-03-15",
    avatarData: null,
    avatarColor: "#1d4ed8",
    requestTicketCount: idx + 2,
    volunteeringDoneCount: idx,
    reportedAccu: idx % 3,
    isOnline: idx % 2 === 0,
    canDeleteUser: true,
  }));
}

test("Find User renders below Reported Account with matching header, search bar, borderless 8-row invisible scroll, and no-tail chevron", () => {
  const css = fs.readFileSync(path.join(ROOT, "web/styles.css"), "utf8");
  const shellPy = fs.readFileSync(path.join(ROOT, "backend/app/admin/dynamic_shell.py"), "utf8");
  const entryMjs = fs.readFileSync(path.join(ROOT, "tools/admin_cli/dynamic_entry.mjs"), "utf8");

  assert.ok(shellPy.includes('"/src/cad/users/cad_find_user_view.js"'));
  assert.ok(shellPy.includes('"/src/cad/users/cad_find_user_bindings.js"'));
  assert.ok(entryMjs.includes('"/src/cad/users/cad_find_user_view.js"'));
  assert.ok(entryMjs.includes('"/src/cad/users/cad_find_user_bindings.js"'));

  assert.ok(css.includes(".cad-find-user-list"));
  assert.ok(css.includes("max-height: 352px;"));
  assert.ok(css.includes("border: 1px solid transparent;"));
  assert.ok(css.includes("scrollbar-width: none !important;"));
  assert.ok(css.includes(".cad-find-user-row") && css.includes("height: 44px;") && css.includes("border: 0;"));

  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/core/icons.js",
    "web/src/cad/shell/cad_state.js",
    "web/src/cad/users/cad_find_user_view.js",
    "web/src/cad/cad_shell.js",
  ], {
    eventBus: { getReportedAccounts: () => [] },
    renderReportedAccountCard: () => "",
    renderDetailPanel: () => "<div>DETAIL</div>",
    renderAuditTrail: () => "<div>AUDIT</div>",
  });

  ctx.findUserDirectory = makeUsers(10);
  const fullCol = ctx.getDetailColumnHtml({ id: "INC-1" }, []);
  const repIdx = fullCol.indexOf("Reported Account");
  const findIdx = fullCol.indexOf("Find User");
  assert.ok(repIdx > 0 && findIdx > repIdx, "Find User must appear below Reported Account");

  const sectionHtml = ctx.renderFindUserSection();
  assert.ok(sectionHtml.includes('id="input-find-user-search"'));
  assert.ok(sectionHtml.includes('id="find-user-list"'));
  assert.ok(sectionHtml.includes("cad-find-user-list"));
  assert.ok(sectionHtml.includes("cad-find-user-avatar"));
  assert.ok(sectionHtml.includes('<path d="m9 18 6-6-6-6"/>'), "ChevronRight without tail must be rendered");
  assert.equal(sectionHtml.includes("divide-y"), false, "Rows must have no horizontal separator lines");
  assert.equal(sectionHtml.includes("<script>x</script>"), false, "Display names must be HTML-escaped");
  assert.equal((sectionHtml.match(/class="cad-find-user-row /g) || []).length, 10);

  const filtered = ctx.CadFindUserView.filterFindUsers(ctx.findUserDirectory, "warga10@commensys");
  assert.equal(filtered.length, 1);
  assert.equal(filtered[0].userId, "usr_10");
});

test("Clicking Find User arrow opens identical Account Profile card supporting direct voice/video call and blur-confirmed delete", async () => {
  const callRequests = [];
  let deletedUserId = null;
  let renderCount = 0;

  const elementsBySelector = new Map();
  const fakeDoc = {
    getElementById: (id) => elementsBySelector.get(`#${id}`) || null,
    querySelectorAll: (sel) => elementsBySelector.get(sel) || [],
  };

  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/core/icons.js",
    "web/src/cad/shell/cad_state.js",
    "web/src/cad/users/cad_find_user_view.js",
    "web/src/cad/users/cad_find_user_bindings.js",
  ], {
    document: fakeDoc,
    showToast: () => {},
    CadVoiceCall: {
      startAdminCall: async (args) => {
        callRequests.push(args);
        return { status: "launched" };
      },
    },
    ApiBridge: {
      fetchAdminUsers: async () => ctx.findUserDirectory,
      deleteUser: async (uid, force) => {
        deletedUserId = { uid, force };
        return { status: "user_deleted", user_id: uid, purged_incident_ids: [] };
      },
    },
  });

  ctx.render = () => {
    renderCount += 1;
  };
  ctx.findUserDirectory = makeUsers(3);
  const openBtn = {
    getAttribute: (k) => (k === "data-user-id" ? "usr_2" : null),
    onclick: null,
  };
  elementsBySelector.set(".btn-open-find-user-profile", [openBtn]);
  ctx.bindFindUserEvents();
  openBtn.onclick({ stopPropagation() {} });
  assert.equal(ctx.selectedFindUserId, "usr_2");
  assert.ok(renderCount >= 1);

  const profileHtml = ctx.renderFindUserSection();
  assert.ok(profileHtml.includes("cad-reporter-drawer"));
  assert.ok(profileHtml.includes("cad-reporter-navy-band"));
  assert.ok(profileHtml.includes("cad-reporter-white-band"));
  assert.ok(profileHtml.includes("Joined in 15 Maret 2026"));
  assert.ok(profileHtml.includes("warga2@commensys.test"));
  assert.ok(profileHtml.includes("Total Request"));
  assert.ok(profileHtml.includes("Total Volunteer"));
  assert.ok(profileHtml.includes("Status"));
  assert.ok(profileHtml.includes("Reported Accu."));
  assert.ok(profileHtml.includes("btn-find-user-call"));
  assert.ok(profileHtml.includes("btn-find-user-video-call"));
  assert.ok(profileHtml.includes("btn-find-user-delete"));

  const voiceBtn = { disabled: false, getAttribute: (k) => (k === "data-user-id" ? "usr_2" : k === "data-call-mode" ? "voice" : null) };
  const videoBtn = { disabled: false, getAttribute: (k) => (k === "data-user-id" ? "usr_2" : k === "data-call-mode" ? "video" : null) };
  const delBtn = { disabled: false, getAttribute: (k) => (k === "data-user-id" ? "usr_2" : null) };
  const yesBtn = { getAttribute: (k) => (k === "data-user-id" ? "usr_2" : null) };
  elementsBySelector.set(".btn-find-user-call", [voiceBtn]);
  elementsBySelector.set(".btn-find-user-video-call", [videoBtn]);
  elementsBySelector.set(".btn-find-user-delete", [delBtn]);
  elementsBySelector.set(".btn-find-user-confirm-delete", [yesBtn]);
  ctx.bindFindUserEvents();

  await voiceBtn.onclick({ stopPropagation() {} });
  await videoBtn.onclick({ stopPropagation() {} });
  assert.deepEqual(callRequests.map((c) => [c.incidentId, c.mode, c.resolved.user_id]), [
    ["SYSTEM-DIRECTORY", "voice", "usr_2"],
    ["SYSTEM-DIRECTORY", "video", "usr_2"],
  ]);

  delBtn.onclick({ stopPropagation() {} });
  assert.equal(ctx.findUserDeleteState.get("usr_2"), "confirm");
  const confirmHtml = ctx.renderFindUserSection();
  assert.ok(confirmHtml.includes('data-state="confirm"'));
  assert.ok(confirmHtml.includes("Delete user "));

  await yesBtn.onclick({ stopPropagation() {} });
  assert.deepEqual(deletedUserId, { uid: "usr_2", force: true });
  assert.equal(ctx.selectedFindUserId, null);
  assert.equal(ctx.findUserDirectory.some((u) => u.userId === "usr_2"), false);
});

test("CAD video call floating card renders semi-blur glass class and keeps local PiP video mounted across cam toggles", () => {
  const css = fs.readFileSync(path.join(ROOT, "web/styles.css"), "utf8");
  assert.ok(css.includes(".cad-call-floating-card.is-video-call"));
  assert.ok(css.includes("backdrop-filter: blur(16px);"));

  let hostHtml = "";
  const fakeDoc = {
    getElementById: (id) => (id === "cad-voice-call-overlay" ? { set innerHTML(v) { hostHtml = v; }, get innerHTML() { return hostHtml; } } : null),
    createElement: () => ({ id: "" }),
    body: { appendChild() {} },
  };
  const ctx = loadVm(["web/src/core/sanitize.js", "web/src/cad/calls/cad_call_ui.js"], { document: fakeDoc });
  ctx.CadCallUi.renderCallCard({
    mode: "video",
    phase: "ringingOut",
    targetName: "Rani",
    statusText: "Memanggil Video In-App...",
    hasLocalVideo: true,
    camOff: true,
    hasRemoteVideo: false,
    remoteCamOff: false,
  });
  assert.ok(hostHtml.includes("cad-call-floating-card is-video-call"));
  assert.ok(hostHtml.includes('id="cad-local-call-video"'));
  assert.ok(hostHtml.includes("opacity:0;pointer-events:none;"));
});

