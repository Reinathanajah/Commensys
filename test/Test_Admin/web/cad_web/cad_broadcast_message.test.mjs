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

test("Broadcast Message renders below Find User and parses all left-panel filter modes with exact typography", () => {
  const shellPy = fs.readFileSync(path.join(ROOT, "backend/app/admin/dynamic_shell.py"), "utf8");
  const entryMjs = fs.readFileSync(path.join(ROOT, "tools/admin_cli/dynamic_entry.mjs"), "utf8");
  assert.ok(shellPy.includes('"/src/cad/users/cad_broadcast_message_view.js"'));
  assert.ok(shellPy.includes('"/src/cad/users/cad_broadcast_message_bindings.js"'));
  assert.ok(entryMjs.includes('"/src/cad/users/cad_broadcast_message_view.js"'));
  assert.ok(entryMjs.includes('"/src/cad/users/cad_broadcast_message_bindings.js"'));

  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/core/icons.js",
    "web/src/cad/shell/cad_state.js",
    "web/src/cad/users/cad_find_user_view.js",
    "web/src/cad/users/cad_broadcast_message_view.js",
    "web/src/cad/cad_shell.js",
  ], {
    eventBus: { getReportedAccounts: () => [] },
    renderReportedAccountCard: () => "",
    renderDetailPanel: () => "<div>DETAIL</div>",
    renderAuditTrail: () => "<div>AUDIT</div>",
  });

  const col = ctx.getDetailColumnHtml({ id: "INC-1" }, []);
  const repIdx = col.indexOf("Reported Account");
  const findIdx = col.indexOf("Find User");
  const bcastIdx = col.indexOf("Broadcast Message");
  assert.ok(repIdx > 0 && findIdx > repIdx && bcastIdx > findIdx);

  // 1. Default (no filter): all online users
  const allHtml = ctx.renderBroadcastMessageSection();
  assert.ok(allHtml.includes('<strong class="font-bold text-gray-900">Pesan akan terkirim</strong>'));
  assert.ok(allHtml.includes("ke seluruh pengguna online"));
  assert.ok(allHtml.includes("0/500"));
  assert.ok(allHtml.includes("is-dimmed"));
  assert.ok(allHtml.includes("M2.01 21L23 12 2.01 3 2 10l15 2-15 2z"));

  // 2. Auto-Locate + Radius 10 Km
  const autoHtml = ctx.renderBroadcastMessageSection({
    filterState: {
      autoLocateEnabled: true,
      centerLat: -6.364,
      centerLng: 106.828,
      radiusM: "10000",
      resolvedLabel: "Beji, Kota Depok, Jawa Barat",
    },
    draft: "Siaga banjir",
  });
  assert.ok(autoHtml.includes("ke Beji, Kota Depok, Jawa Barat"));
  assert.ok(autoHtml.includes('<strong class="font-bold text-gray-900">dengan radius</strong>'));
  assert.ok(autoHtml.includes('<span class="font-normal cad-stat-red text-[#dc2626]">10 Km</span>'));
  assert.ok(autoHtml.includes("12/500"));
  assert.equal(autoHtml.includes('id="btn-send-admin-broadcast" class="cad-broadcast-send-btn is-dimmed"'), false);

  // 3. Sub-city Kecamatan + Jarak Terluar 5 Km
  const outerHtml = ctx.renderBroadcastMessageSection({
    filterState: {
      provinceId: "32",
      provinceName: "Jawa Barat",
      regencyId: "32.76",
      regencyName: "Kota Depok",
      districtId: "32.76.06",
      districtName: "Beji",
      outerDistanceM: "5000",
    },
    draft: "Evakuasi segera",
  });
  assert.ok(outerHtml.includes("ke Beji, Kota Depok, Jawa Barat, Indonesia"));
  assert.ok(outerHtml.includes('<strong class="font-bold text-gray-900">dengan jarak terluar</strong>'));
  assert.ok(outerHtml.includes('<span class="font-normal cad-stat-red text-[#dc2626]">5 Km</span>'));

  // 4. Sub-city WITHOUT Jarak Terluar disables send button
  const missingOuterHtml = ctx.renderBroadcastMessageSection({
    filterState: {
      provinceId: "32",
      provinceName: "Jawa Barat",
      regencyId: "32.76",
      regencyName: "Kota Depok",
      districtId: "32.76.06",
      districtName: "Beji",
      outerDistanceM: "",
    },
    draft: "Harus terblokir",
  });
  assert.ok(missingOuterHtml.includes("is-dimmed"));
});

test("Broadcast Message bindings enforce 500-char ceiling, toggle dimmed send triangle, and dispatch payload", async () => {
  const sentPayloads = [];
  const toasts = [];
  const countEl = {
    textContent: "0/500",
    classes: new Set(["text-gray-500"]),
    classList: {
      toggle(c, force) {
        if (force) countEl.classes.add(c);
        else countEl.classes.delete(c);
      },
    },
  };
  const sendBtn = {
    disabled: true,
    classes: new Set(["is-dimmed"]),
    attrs: new Map(),
    classList: {
      toggle(c, force) {
        if (force) sendBtn.classes.add(c);
        else sendBtn.classes.delete(c);
      },
    },
    setAttribute(k, v) { sendBtn.attrs.set(k, v); },
    removeAttribute(k) { sendBtn.attrs.delete(k); },
    onclick: null,
  };
  const taEl = { value: "", oninput: null };

  const fakeDoc = {
    getElementById: (id) => (
      id === "input-admin-broadcast-message" ? taEl
        : id === "btn-send-admin-broadcast" ? sendBtn
          : id === "cad-broadcast-char-count" ? countEl
            : null
    ),
  };

  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/cad/shell/cad_state.js",
    "web/src/cad/users/cad_broadcast_message_view.js",
    "web/src/cad/users/cad_broadcast_message_bindings.js",
  ], {
    document: fakeDoc,
    showToast: (msg, lvl) => toasts.push([msg, lvl]),
    playConfirm: () => {},
    hydrateAuditLogsFromApi: async () => {},
    ApiBridge: {
      sendAdminBroadcastMessage: async (body) => {
        sentPayloads.push(body);
        return { ok: true, recipient_count: 3, broadcast_id: "BCAST-1" };
      },
    },
  });

  ctx.cadLocationFilter.autoLocateEnabled = true;
  ctx.cadLocationFilter.centerLat = -6.364;
  ctx.cadLocationFilter.centerLng = 106.828;
  ctx.cadLocationFilter.radiusM = "5000";
  ctx.cadLocationFilter.resolvedLabel = "Beji, Kota Depok, Jawa Barat";

  ctx.bindBroadcastMessageEvents();

  // Typing > 500 chars clamps to 500 and un-dims button
  taEl.oninput({ target: { value: "X".repeat(540) } });
  assert.equal(ctx.adminBroadcastDraft.length, 500);
  assert.equal(countEl.textContent, "500/500");
  assert.equal(sendBtn.disabled, false);
  assert.equal(sendBtn.classes.has("is-dimmed"), false);

  // Whitespace-only dims & disables button again
  taEl.oninput({ target: { value: "   \n  " } });
  assert.equal(sendBtn.disabled, true);
  assert.equal(sendBtn.classes.has("is-dimmed"), true);

  // Valid message dispatches cleanly and resets draft
  taEl.oninput({ target: { value: "Mohon tetap di area aman." } });
  await sendBtn.onclick();
  assert.equal(sentPayloads.length, 1);
  assert.equal(sentPayloads[0].message, "Mohon tetap di area aman.");
  assert.equal(sentPayloads[0].auto_locate_enabled, true);
  assert.equal(sentPayloads[0].radius_m, 5000);
  assert.equal(ctx.adminBroadcastDraft, "");
  assert.equal(taEl.value, "");
  assert.ok(toasts.some(([m]) => m.includes("3 pengguna online")));
});

