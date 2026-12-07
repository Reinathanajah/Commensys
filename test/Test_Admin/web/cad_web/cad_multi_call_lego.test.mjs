import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import vm from "node:vm";

const ROOT = path.resolve(process.cwd());

function loadVm(relPaths, extras = {}) {
  const ctx = {
    console, setTimeout, clearTimeout, setInterval, clearInterval,
    Date, Math, JSON, Map, Set, Array, Object, String, Number, Boolean, RegExp, Promise,
    innerWidth: 1440, innerHeight: 900,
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

test("Find User expands clicked profile inline with slide animation without consuming rows above or below", () => {
  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/core/icons.js",
    "web/src/cad/shell/cad_state.js",
    "web/src/cad/users/cad_find_user_view.js",
  ]);
  const users = [1, 2, 3, 4, 5].map((n) => ({
    userId: `usr_${n}`,
    displayName: `Warga ${n}`,
    username: `warga_${n}`,
    email: `warga${n}@commensys.test`,
    role: "reporter",
    joinedIn: "2026-03-15",
    isOnline: n % 2 === 0,
    canDeleteUser: true,
  }));
  const slideMap = new Map([["usr_2", "open"]]);
  const html = ctx.renderFindUserSection({ users, selectedUserId: "usr_2", slideMap });

  assert.ok(html.includes('id="find-user-list"'), "List container must remain present");
  assert.ok(html.includes("has-expanded-profile"));
  assert.ok(html.includes('data-find-stage-user-id="usr_2"'));
  assert.ok(html.includes('data-slide-dir="open"'));
  assert.ok(html.includes('data-find-user-profile-id="usr_2"'));
  assert.ok(html.includes('data-user-id="usr_1"'), "Rows above clicked user must remain visible");
  assert.ok(html.includes('data-user-id="usr_3"'), "Rows below clicked user must NOT be consumed");
  assert.ok(html.includes('data-user-id="usr_5"'), "All remaining rows below must remain reachable");
  const idx1 = html.indexOf("Warga 1");
  const idxProfile2 = html.indexOf('data-find-user-profile-id="usr_2"');
  const idx3 = html.indexOf("Warga 3");
  assert.ok(idx1 > 0 && idxProfile2 > idx1 && idx3 > idxProfile2, "Profile must slide inline between row n-1 and row n+1");
});

test("Admin CAD supports unlimited concurrent N-user calls, uniform +30% pop-out size, Lego grouping with even/odd flexible menu, and live delete eviction", async () => {
  let overlayHtml = "";
  const overlayEl = {
    id: "cad-voice-call-overlay",
    className: "",
    set innerHTML(v) { overlayHtml = v; },
    get innerHTML() { return overlayHtml; },
    querySelectorAll: () => [],
  };
  const fakeDoc = {
    getElementById: (id) => (id === "cad-voice-call-overlay" ? overlayEl : null),
    querySelector: () => null,
    querySelectorAll: () => [],
    createElement: () => ({ id: "", className: "", setAttribute() {}, querySelector() { return null; } }),
    body: { appendChild() {} },
  };
  const sentSignals = [];

  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/cad/calls/cad_call_media.js",
    "web/src/cad/calls/cad_call_renegotiate.js",
    "web/src/cad/calls/cad_call_livekit.js",
    "web/src/cad/calls/cad_call_group_ops.js",
    "web/src/cad/calls/cad_call_stage_view.js",
    "web/src/cad/calls/cad_call_lego_drag.js",
    "web/src/cad/calls/cad_call_lego_store.js",
    "web/src/cad/calls/cad_call_ui.js",
    "web/src/cad/calls/cad_voice_call.js",
    "web/src/cad/socket/cad_ws_router.js",
  ], {
    document: fakeDoc,
    showToast: () => {},
    ApiBridge: {
      sendCallSignal: async (incId, uid, body) => { sentSignals.push({ incId, uid, body }); return { delivered: true }; },
      clearCallSignals: async () => ({ cleared: true }),
      mergeCallSessions: async (body) => ({ ok: true, session: { id: `lego_${body.groupId}`, room_name: `commensys-${body.groupId}` }, livekit: { configured: false } }),
      splitCallSession: async () => ({ ok: true }),
      updateCallSessionMedia: async () => ({ ok: true }),
    },
  });

  // 1. Uniform +30% pop-out geometry for Voice & Video
  assert.equal(ctx.CadCallStageView.POPOUT_SCALE, 1.3);
  assert.equal(ctx.CadCallStageView.POPOUT_TILE_W, Math.round(ctx.CadCallStageView.DOCK_BASE_W * 1.3));
  assert.equal(ctx.CadCallStageView.POPOUT_TILE_H, Math.round(ctx.CadCallStageView.DOCK_BASE_H * 1.3));

  // 2. Launch 5 simultaneous concurrent calls (mix of Voice and Video)
  const launched = [];
  for (let i = 1; i <= 5; i++) {
    const mode = i % 2 === 0 ? "video" : "voice";
    const res = await ctx.CadVoiceCall.startAdminCall({
      incidentId: "SYSTEM-DIRECTORY",
      inc: { reporterRef: `usr_${i}`, reporterName: `Warga ${i}` },
      resolved: { user_id: `usr_${i}`, display_name: `Warga ${i}` },
      mode,
    });
    assert.equal(res.status, "launched");
    launched.push(res);
  }
  assert.equal(ctx.CadVoiceCall.getSessions().length, 5, "All 5 concurrent calls must stay active simultaneously");

  // Pop-out voice & video boxes must have identical width & height
  const voiceFloat = ctx.CadCallStageView.renderFloatingCallBox(ctx.CadVoiceCall.getSessions()[0]);
  const videoFloat = ctx.CadCallStageView.renderFloatingCallBox(ctx.CadVoiceCall.getSessions()[1]);
  const expectedDim = `width:${ctx.CadCallStageView.POPOUT_TILE_W}px;height:${ctx.CadCallStageView.POPOUT_TILE_H}px;`;
  assert.ok(voiceFloat.includes(expectedDim), "Voice pop-out must use uniform +30% size");
  assert.ok(videoFloat.includes(expectedDim), "Video pop-out must match Voice pop-out exact size");

  // 3. Lego Plug-and-Chug: 2 calls (EVEN -> bottom-center menu)
  const g2 = ctx.CadVoiceCall.groupCalls(`call:${launched[0].callId}`, `call:${launched[1].callId}`);
  assert.ok(g2 && g2.callIds.length === 2);
  assert.ok(overlayHtml.includes('data-tile-count="2"'));
  assert.ok(overlayHtml.includes('data-menu-layout="even-bottom-center"'));
  assert.equal(overlayHtml.includes('data-menu-layout="odd-lego-slot"'), false);

  // 4. Lego Plug-and-Chug: 3 calls (ODD -> unified control brick docked into empty bottom-right Lego slot)
  const g3 = ctx.CadVoiceCall.groupCalls(`call:${launched[2].callId}`, `group:${g2.id}`);
  assert.ok(g3 && g3.callIds.length === 3);
  assert.ok(overlayHtml.includes('data-tile-count="3"'));
  assert.ok(overlayHtml.includes('data-menu-layout="odd-lego-slot"'));
  assert.ok(overlayHtml.includes("cad-lego-controls-slot is-odd-lego-slot"));

  // 5. Lego Plug-and-Chug: 4 calls (EVEN -> switches back to bottom-center bar)
  const g4 = ctx.CadVoiceCall.groupCalls(`call:${launched[3].callId}`, `group:${g2.id}`);
  assert.ok(g4 && g4.callIds.length === 4);
  assert.ok(overlayHtml.includes('data-tile-count="4"'));
  assert.ok(overlayHtml.includes('data-menu-layout="even-bottom-center"'));

  // 6. Lego Plug-and-Chug: 5 calls (ODD -> switches cleanly to odd Lego slot)
  const g5 = ctx.CadVoiceCall.groupCalls(`call:${launched[4].callId}`, `group:${g2.id}`);
  assert.ok(g5 && g5.callIds.length === 5);
  assert.ok(overlayHtml.includes('data-tile-count="5"'));
  assert.ok(overlayHtml.includes('data-menu-layout="odd-lego-slot"'));

  // 7. Group controls affect all group members uniformly
  ctx.CadVoiceCall.toggleGroupMute(g5.id);
  assert.ok(ctx.CadVoiceCall.getSessions().every((s) => s.muted === true));
  ctx.CadVoiceCall.toggleGroupSpeaker(g5.id);
  assert.ok(ctx.CadVoiceCall.getSessions().every((s) => s.speakerOff === true));

  // 8. Unplugging 1 call from 5 -> group drops to 4 (even-bottom-center) + 1 standalone floating call
  const unplugged = ctx.CadVoiceCall.unplugCallFromGroup(launched[4].callId);
  assert.equal(unplugged.placement, "floating");
  assert.equal(ctx.CadVoiceCall.getGroups()[0].callIds.length, 4);
  assert.ok(overlayHtml.includes('data-tile-count="4"'));
  assert.ok(overlayHtml.includes('data-menu-layout="even-bottom-center"'));

  // 9. Live user deletion via WS automatically closes active call for deleted user while keeping others live
  ctx.findUserDirectory = [{ userId: "usr_1", displayName: "Warga 1" }, { userId: "usr_2", displayName: "Warga 2" }];
  ctx.selectedFindUserId = "usr_1";
  const routed = ctx.CadWsRouter.routeWsMessage(
    { type: "admin.users_updated", action: "user_deleted", user_id: "usr_1" },
    { bus: {}, renderFn: () => {} },
  );
  assert.equal(routed, true);
  await new Promise((r) => setTimeout(r, 15));
  assert.equal(ctx.selectedFindUserId, null);
  assert.equal(ctx.findUserDirectory.some((u) => u.userId === "usr_1"), false);
  assert.equal(ctx.CadVoiceCall.getSessions().some((s) => s.targetUserId === "usr_1"), false);
  assert.equal(ctx.CadVoiceCall.getSessions().length, 4, "Other 4 concurrent calls must stay live");

  await ctx.CadVoiceCall.endAdminCall(null);
  assert.equal(ctx.CadVoiceCall.getSessions().length, 0);
});

test("All new and updated CAD call/find-user scripts stay strictly within <= 350 LOC and register in dynamic shells", () => {
  const shellPy = fs.readFileSync(path.join(ROOT, "backend/app/admin/dynamic_shell.py"), "utf8");
  const entryMjs = fs.readFileSync(path.join(ROOT, "tools/admin_cli/dynamic_entry.mjs"), "utf8");
  const scripts = [
    "/assets/vendor/livekit-client.umd.min.js",
    "/src/cad/calls/cad_call_media.js",
    "/src/cad/calls/cad_call_renegotiate.js",
    "/src/cad/calls/cad_call_livekit.js",
    "/src/cad/calls/cad_call_group_ops.js",
    "/src/cad/calls/cad_call_stage_view.js",
    "/src/cad/calls/cad_call_lego_drag.js",
    "/src/cad/calls/cad_call_lego_store.js",
    "/src/cad/calls/cad_call_ui.js",
    "/src/cad/calls/cad_voice_call.js",
  ];
  for (const s of scripts) {
    assert.ok(shellPy.includes(`"${s}"`), `Missing ${s} in dynamic_shell.py`);
    assert.ok(entryMjs.includes(`"${s}"`), `Missing ${s} in dynamic_entry.mjs`);
    if (!s.startsWith("/assets/")) {
      const loc = fs.readFileSync(path.join(ROOT, "web", s), "utf8").split(/\r?\n/).length;
      assert.ok(loc <= 350, `${s} exceeded 350 LOC (${loc})`);
    }
  }
});

test("Direct top-layer launch, frameless UI (zero topbar/corner icons), adaptive PiP sizing, long-hold split, and strict cross-block media segregation", async () => {
  let overlayHtml = "";
  const overlayEl = {
    id: "cad-voice-call-overlay",
    className: "",
    set innerHTML(v) { overlayHtml = v; },
    get innerHTML() { return overlayHtml; },
    querySelectorAll: () => [],
  };
  const listeners = new Map();
  const fakeDoc = {
    getElementById: (id) => (id === "cad-voice-call-overlay" ? overlayEl : null),
    querySelector: () => null,
    querySelectorAll: () => [],
    createElement: () => ({ id: "", className: "", setAttribute() {}, querySelector() { return null; } }),
    body: { appendChild() {} },
  };
  const mediaUpdates = [];
  const sentSignals = [];

  class FakeTrack {
    constructor(kind) { this.kind = kind; this.enabled = true; this.readyState = "live"; }
    clone() { return new FakeTrack(this.kind); }
    stop() { this.readyState = "ended"; }
  }
  class FakeStream {
    constructor(tracks = []) { this._t = [...tracks]; }
    getTracks() { return [...this._t]; }
    getAudioTracks() { return this._t.filter((t) => t.kind === "audio"); }
    getVideoTracks() { return this._t.filter((t) => t.kind === "video"); }
    addTrack(t) { this._t.push(t); }
  }

  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/cad/calls/cad_call_media.js",
    "web/src/cad/calls/cad_call_renegotiate.js",
    "web/src/cad/calls/cad_call_livekit.js",
    "web/src/cad/calls/cad_call_group_ops.js",
    "web/src/cad/calls/cad_call_stage_view.js",
    "web/src/cad/calls/cad_call_lego_drag.js",
    "web/src/cad/calls/cad_call_lego_store.js",
    "web/src/cad/calls/cad_call_ui.js",
    "web/src/cad/calls/cad_voice_call.js",
  ], {
    document: fakeDoc,
    MediaStream: FakeStream,
    navigator: {
      mediaDevices: {
        getUserMedia: async ({ video }) => new FakeStream(video ? [new FakeTrack("audio"), new FakeTrack("video")] : [new FakeTrack("audio")]),
      },
    },
    addEventListener: (ev, fn) => listeners.set(ev, fn),
    removeEventListener: (ev) => listeners.delete(ev),
    showToast: () => {},
    ApiBridge: {
      sendCallSignal: async (incId, uid, body) => { sentSignals.push({ incId, uid, body }); return { delivered: true }; },
      clearCallSignals: async () => ({ cleared: true }),
      mergeCallSessions: async (body) => ({ ok: true, session: { id: `lego_${body.groupId}`, room_name: `commensys-${body.groupId}` }, livekit: { configured: false } }),
      splitCallSession: async () => ({ ok: true }),
      updateCallSessionMedia: async (sid, media) => { mediaUpdates.push({ sid, media }); return { ok: true }; },
    },
  });

  // Even when anchor is supplied, call MUST launch directly on top floating layer (never docked!)
  const a = await ctx.CadVoiceCall.startAdminCall({
    incidentId: "SYSTEM-DIRECTORY",
    resolved: { user_id: "usr_a", display_name: "Alice" },
    mode: "voice",
    anchor: { type: "find_user", userId: "usr_a" },
  });
  const b = await ctx.CadVoiceCall.startAdminCall({
    incidentId: "SYSTEM-DIRECTORY",
    resolved: { user_id: "usr_b", display_name: "Bob" },
    mode: "video",
    anchor: { type: "find_user", userId: "usr_b" },
  });
  const sessions = ctx.CadVoiceCall.getSessions();
  assert.equal(sessions[0].placement, "floating");
  assert.equal(sessions[1].placement, "floating");
  assert.equal(overlayHtml.includes("cad-call-topbar"), false, "Topbar header must be completely removed");
  assert.equal(overlayHtml.includes("cad-lego-tile-actions"), false, "Corner overlay icons must be completely removed");
  assert.ok(overlayHtml.includes("cad-call-local-pip is-standalone-spacious"), "Standalone video uses spacious Admin PiP");

  // Group 1 Voice + 1 Video -> 1-vs-1 conflict MUST default to 'voice' (Admin PiP hidden, ringing label & video peer downgraded)!
  const grp = ctx.CadVoiceCall.groupCalls(`call:${a.callId}`, `call:${b.callId}`);
  assert.ok(grp);
  assert.equal(grp.mode, "voice", "1-vs-1 voice/video conflict must default to voice call");
  assert.equal(grp.lastResolution.reason, "conflict_default_voice");
  assert.equal(ctx.CadVoiceCall.getSessions().find((s) => s.callId === b.callId).statusText, "Memanggil Suara...");
  assert.equal(overlayHtml.includes("cad-call-topbar"), false);
  assert.equal(overlayHtml.includes("cad-lego-tile-actions"), false);
  assert.ok(overlayHtml.includes('data-call-mode="voice"'));
  assert.ok(overlayHtml.includes('data-participant-count="3"'), "Admin is counted as participant (2 remote + 1 admin = 3)");
  await new Promise((r) => setTimeout(r, 20));
  assert.ok(
    sentSignals.some((x) => x.uid === "usr_b" && x.body?.signalType === "media_mode" && x.body?.payload?.mediaType === "voice"),
    "Downgraded video peer must receive media_mode='voice'",
  );

  // Admin enables group camera -> 2-tile Lego block becomes Video majority, showing compact Admin PiP & updated ringing labels
  await ctx.CadVoiceCall.toggleGroupCamera(grp.id);
  assert.equal(grp.mode, "video");
  assert.equal(ctx.CadVoiceCall.getSessions().find((s) => s.callId === a.callId).statusText, "Memanggil Video...");
  assert.ok(overlayHtml.includes("cad-call-local-pip is-lego-compact"), "Lego video group uses compact Admin PiP");
  assert.ok(overlayHtml.includes('data-call-mode="video"'));

  // Now drag a 3rd VOICE call (Dewi Lestari) into the 2-tile VIDEO-majority Lego block -> newly inserted call MUST auto-upgrade to 'video' AND flip ringing label!
  const d = await ctx.CadVoiceCall.startAdminCall({
    incidentId: "SYSTEM-DIRECTORY",
    resolved: { user_id: "usr_d", display_name: "Dewi Lestari" },
    mode: "voice",
  });
  const grp3 = ctx.CadVoiceCall.groupCalls(`call:${d.callId}`, `group:${grp.id}`);
  assert.ok(grp3);
  assert.equal(grp3.mode, "video", "Major video Lego block must convert newly inserted voice call to video");
  assert.equal(grp3.lastResolution.reason, "major_video_majority");
  const sd = ctx.CadVoiceCall.getSessions().find((s) => s.callId === d.callId);
  assert.equal(sd.mode, "video", "Inserted voice session must immediately switch to video");
  assert.equal(sd.statusText, "Memanggil Video...", "Inserted ringing voice tile must immediately show 'Memanggil Video...'");
  assert.equal(overlayHtml.includes("Memanggil Suara..."), false, "No tile in video-majority group may keep stale 'Memanggil Suara...'");
  await new Promise((r) => setTimeout(r, 20));
  assert.ok(
    sentSignals.some((x) => x.uid === "usr_d" && x.body?.signalType === "media_mode" && x.body?.payload?.mediaType === "video"),
    "Inserted voice peer must receive media_mode='video' auto-upgrade signal",
  );
  assert.ok(
    mediaUpdates.some((u) => u.sid === d.callId && u.media === "video"),
    "Inserted voice peer must persist backend media upgrade to 'video'",
  );
  // Unplug d back out so the 2-tile hold-split test runs cleanly on a & b
  ctx.CadVoiceCall.unplugCallFromGroup(d.callId);
  await ctx.CadVoiceCall.endAdminCall(d.callId, null);

  // Pure conflict/majority matrix verification (tie 2V+2A -> voice, major 2A+1V -> voice, major 3V+2A -> video)
  const R = ctx.CadCallLegoStore.resolveLegoMergeMediaMode;
  assert.equal(R([{ callId: "v1", mode: "video" }], [{ callId: "a1", mode: "voice" }]).mode, "voice");
  assert.equal(R([{ callId: "a1", mode: "voice" }], [{ callId: "v1", mode: "video" }, { callId: "v2", mode: "video" }]).mode, "video");
  assert.equal(R([{ callId: "v1", mode: "video" }], [{ callId: "a1", mode: "voice" }, { callId: "a2", mode: "voice" }]).mode, "voice");
  assert.equal(
    R([{ callId: "v1", mode: "video" }, { callId: "v2", mode: "video" }], [{ callId: "a1", mode: "voice" }, { callId: "a2", mode: "voice" }]).mode,
    "voice",
  );
  assert.equal(
    R([{ callId: "a1", mode: "voice" }, { callId: "a2", mode: "voice" }], [{ callId: "v1", mode: "video" }, { callId: "v2", mode: "video" }, { callId: "v3", mode: "video" }]).mode,
    "video",
  );

  // Long-hold on a Lego tile separates it cleanly!
  let unpluggedId = null;
  let pointerDownCb = null;
  const fakeTile = {
    getAttribute: (k) => (k === "data-call-id" ? a.callId : null),
    classList: { add() {}, remove() {} },
    closest: (sel) => (sel.includes("cad-lego-tile") ? fakeTile : null),
  };
  const fakeGroupEl = {
    addEventListener: (ev, fn) => { if (ev === "pointerdown") pointerDownCb = fn; },
    classList: { add() {}, remove() {} },
  };
  ctx.CadCallLegoDrag.bindFloatingDrag(fakeGroupEl, `group:${grp.id}`, {
    onUnplug: (cid) => { unpluggedId = cid; },
  });
  pointerDownCb({ button: 0, clientX: 120, clientY: 120, target: fakeTile, preventDefault() {} });
  await new Promise((r) => setTimeout(r, ctx.CadCallLegoDrag.HOLD_SEPARATE_MS + 50));
  assert.equal(unpluggedId, a.callId, "Long-hold on Lego tile must trigger separation");

  // Unplug separates back into 2 standalone blocks with STRICT media segregation!
  ctx.CadVoiceCall.unplugCallFromGroup(a.callId);
  await new Promise((r) => setTimeout(r, 20));
  const sa = ctx.CadVoiceCall.getSessions().find((s) => s.callId === a.callId);
  const sb = ctx.CadVoiceCall.getSessions().find((s) => s.callId === b.callId);
  assert.notEqual(sa.localStream, sb.localStream, "Separated blocks must NEVER share a MediaStream instance");
  assert.notEqual(sa.localStream.getAudioTracks()[0], sb.localStream.getAudioTracks()[0], "Audio tracks must be isolated clones");

  // Mutating Mute, Speaker, and Camera on Block A must NOT affect Block B!
  const bMutedBefore = sb.muted;
  const bSpkBefore = sb.speakerOff;
  const bCamBefore = sb.camOff;
  ctx.CadVoiceCall.toggleMute(a.callId);
  ctx.CadVoiceCall.toggleSpeaker(a.callId);
  await ctx.CadVoiceCall.toggleCamera(a.callId);
  assert.equal(sb.muted, bMutedBefore, "Toggling Mute on A must NOT change B");
  assert.equal(sb.speakerOff, bSpkBefore, "Toggling Speaker on A must NOT change B");
  assert.equal(sb.camOff, bCamBefore, "Toggling Camera on A must NOT change B");
  assert.equal(sa.localStream.getAudioTracks()[0].enabled, !sa.muted);
  assert.equal(sb.localStream.getAudioTracks()[0].enabled, !sb.muted);

  // Voice -> Video upgrade on standalone call persists video mode!
  const c = await ctx.CadVoiceCall.startAdminCall({
    incidentId: "SYSTEM-DIRECTORY",
    resolved: { user_id: "usr_c", display_name: "Charlie" },
    mode: "voice",
  });
  await ctx.CadVoiceCall.toggleCamera(c.callId);
  const sc = ctx.CadVoiceCall.getSessions().find((s) => s.callId === c.callId);
  assert.equal(sc.mode, "video");
  assert.ok(mediaUpdates.some((u) => u.sid === c.callId && u.media === "video"));

  await ctx.CadVoiceCall.endAdminCall(null);
});

test("Lego threads run independently (NOT AND): answered peer keeps running while another rings or is in another call", async () => {
  let overlayHtml = "";
  const overlayEl = {
    id: "cad-voice-call-overlay",
    className: "",
    set innerHTML(v) { overlayHtml = v; },
    get innerHTML() { return overlayHtml; },
    querySelectorAll: () => [],
  };
  const fakeDoc = {
    getElementById: (id) => (id === "cad-voice-call-overlay" ? overlayEl : null),
    querySelector: () => null,
    querySelectorAll: () => [],
    createElement: () => ({ id: "", className: "", setAttribute() {}, querySelector() { return null; } }),
    body: { appendChild() {} },
  };
  const toasts = [];
  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/cad/calls/cad_call_media.js",
    "web/src/cad/calls/cad_call_renegotiate.js",
    "web/src/cad/calls/cad_call_livekit.js",
    "web/src/cad/calls/cad_call_group_ops.js",
    "web/src/cad/calls/cad_call_stage_view.js",
    "web/src/cad/calls/cad_call_lego_drag.js",
    "web/src/cad/calls/cad_call_lego_store.js",
    "web/src/cad/calls/cad_call_ui.js",
    "web/src/cad/calls/cad_voice_call.js",
  ], {
    document: fakeDoc,
    showToast: (msg) => toasts.push(msg),
    ApiBridge: {
      sendCallSignal: async (_inc, uid, body) => ({
        delivered: true,
        ...(uid === "u_busy" && body.signalType === "offer" ? { inAnotherCall: true, callWaiting: true } : {}),
      }),
      clearCallSignals: async () => ({ cleared: true }),
      mergeCallSessions: async (body) => ({ ok: true, session: { id: `lego_${body.groupId}`, media_type: body.mediaType }, livekit: { configured: false } }),
      splitCallSession: async () => ({ ok: true }),
      updateCallSessionMedia: async () => ({ ok: true }),
    },
  });

  // 1. User A answers individually (becomes active), User B is still ringing, then merged into Lego -> A stays active while B keeps ringing!
  const a = await ctx.CadVoiceCall.startAdminCall({ incidentId: "INC-1", resolved: { user_id: "u_a", display_name: "Andi" }, mode: "video" });
  const sa0 = ctx.CadVoiceCall.getSessions().find((s) => s.callId === a.callId);
  sa0.pc = { signalingState: "have-local-offer", setRemoteDescription: async () => {} };
  await ctx.CadVoiceCall.handleIncomingSignalPacket({ call_id: a.callId, signal_type: "answer", payload: { sdp: { type: "answer", sdp: "v=0" } }, created_at_ms: 100 });
  assert.equal(sa0.phase, "active", "User A must already be active before merge");

  const b = await ctx.CadVoiceCall.startAdminCall({ incidentId: "INC-1", resolved: { user_id: "u_b", display_name: "Budi" }, mode: "video" });
  const grp = ctx.CadVoiceCall.groupCalls(`call:${b.callId}`, `call:${a.callId}`);
  assert.ok(grp);
  const sa = ctx.CadVoiceCall.getSessions().find((s) => s.callId === a.callId);
  const sb = ctx.CadVoiceCall.getSessions().find((s) => s.callId === b.callId);
  assert.equal(sa.phase, "active", "User A must remain active inside Lego while User B is still ringing");
  assert.equal(sb.phase, "ringingOut", "User B must remain ringing independently until User B answers");

  // If User B rejects, ONLY User B tears down while User A keeps running uninterrupted!
  await ctx.CadVoiceCall.handleIncomingSignalPacket({ call_id: b.callId, signal_type: "reject", payload: {}, created_at_ms: 200 });
  assert.equal(ctx.CadVoiceCall.getSessions().length, 1);
  assert.equal(ctx.CadVoiceCall.getSessions()[0].callId, a.callId);
  assert.equal(ctx.CadVoiceCall.getSessions()[0].phase, "active");

  // 2. Calling a user who is currently in another call shows 'Dalam panggilan lain...' on CAD tile
  const busyCall = await ctx.CadVoiceCall.startAdminCall({ incidentId: "INC-1", resolved: { user_id: "u_busy", display_name: "Citra" }, mode: "voice" });
  const sBusy = ctx.CadVoiceCall.getSessions().find((s) => s.callId === busyCall.callId);
  assert.equal(sBusy.inAnotherCall, true);
  assert.equal(sBusy.statusText, "Dalam panggilan lain...");
  assert.ok(overlayHtml.includes("Dalam panggilan lain..."));
  assert.ok(toasts.some((m) => m.includes("dalam panggilan lain")));

  await ctx.CadVoiceCall.endAdminCall(null);
});

test("Call control menu toggles patch DOM in-place (0 innerHTML rebuilds) and respond instantaneously before slow network signaling", async () => {
  let innerHtmlWrites = 0;
  let overlayHtml = "";
  const makeBtn = () => {
    const classes = new Set();
    return {
      title: "",
      innerHTML: "",
      attrs: {},
      setAttribute(k, v) { this.attrs[k] = v; },
      classList: {
        toggle(c, force) { if (force) classes.add(c); else classes.delete(c); },
        contains(c) { return classes.has(c); },
      },
    };
  };
  const groupBtns = { mute: makeBtn(), cam: makeBtn(), speaker: makeBtn() };
  const pipEl = { style: { opacity: "1", pointerEvents: "auto" } };
  const groupNode = {
    querySelector(sel) {
      if (sel.includes("btn-cad-call-mute")) return groupBtns.mute;
      if (sel.includes("btn-cad-call-cam")) return groupBtns.cam;
      if (sel.includes("btn-cad-call-speaker")) return groupBtns.speaker;
      if (sel.includes("data-local-video-for")) return pipEl;
      return null;
    },
  };
  const overlayEl = {
    id: "cad-voice-call-overlay",
    className: "",
    set innerHTML(v) { innerHtmlWrites += 1; overlayHtml = v; },
    get innerHTML() { return overlayHtml; },
    querySelector(sel) { return sel.includes("data-group-id=") ? groupNode : null; },
    querySelectorAll: () => [],
  };
  const fakeDoc = {
    getElementById: (id) => (id === "cad-voice-call-overlay" ? overlayEl : null),
    querySelector: () => null,
    querySelectorAll: () => [],
    createElement: () => ({ id: "", className: "", setAttribute() {}, querySelector() { return null; } }),
    body: { appendChild() {} },
  };
  class FakeTrack {
    constructor(kind) { this.kind = kind; this.enabled = true; this.readyState = "live"; }
    clone() { return new FakeTrack(this.kind); }
    stop() { this.readyState = "ended"; }
  }
  class FakeStream {
    constructor(tracks = []) { this._t = [...tracks]; }
    getTracks() { return [...this._t]; }
    getAudioTracks() { return this._t.filter((t) => t.kind === "audio"); }
    getVideoTracks() { return this._t.filter((t) => t.kind === "video"); }
    addTrack(t) { this._t.push(t); }
  }

  let slowSignalResolved = false;
  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/cad/calls/cad_call_media.js",
    "web/src/cad/calls/cad_call_renegotiate.js",
    "web/src/cad/calls/cad_call_livekit.js",
    "web/src/cad/calls/cad_call_group_ops.js",
    "web/src/cad/calls/cad_call_stage_view.js",
    "web/src/cad/calls/cad_call_lego_drag.js",
    "web/src/cad/calls/cad_call_lego_store.js",
    "web/src/cad/calls/cad_call_ui.js",
    "web/src/cad/calls/cad_voice_call.js",
  ], {
    document: fakeDoc,
    MediaStream: FakeStream,
    navigator: {
      mediaDevices: {
        getUserMedia: async ({ video }) => new FakeStream(video ? [new FakeTrack("audio"), new FakeTrack("video")] : [new FakeTrack("audio")]),
      },
    },
    showToast: () => {},
    ApiBridge: {
      sendCallSignal: async () => { await new Promise((r) => setTimeout(r, 120)); slowSignalResolved = true; return { delivered: true }; },
      clearCallSignals: async () => ({ cleared: true }),
      mergeCallSessions: async (body) => ({ ok: true, session: { id: `lego_${body.groupId}`, media_type: body.mediaType }, livekit: { configured: false } }),
      splitCallSession: async () => ({ ok: true }),
      updateCallSessionMedia: async () => ({ ok: true }),
    },
  });

  const a = await ctx.CadVoiceCall.startAdminCall({ incidentId: "INC-1", resolved: { user_id: "u1", display_name: "Bima" }, mode: "video" });
  const b = await ctx.CadVoiceCall.startAdminCall({ incidentId: "INC-1", resolved: { user_id: "u2", display_name: "Fikri" }, mode: "video" });
  const grp = ctx.CadVoiceCall.groupCalls(`call:${a.callId}`, `call:${b.callId}`);
  const writesBeforeToggles = innerHtmlWrites;

  // Toggle Mute & Speaker: 0 innerHTML rebuilds!
  ctx.CadVoiceCall.toggleGroupMute(grp.id);
  ctx.CadVoiceCall.toggleGroupSpeaker(grp.id);
  assert.equal(innerHtmlWrites, writesBeforeToggles, "Mute & Speaker toggles must patch in-place with 0 innerHTML rebuilds");
  assert.equal(groupBtns.mute.classList.contains("is-active"), true);
  assert.equal(groupBtns.speaker.classList.contains("is-active"), false);

  // Toggle Camera OFF: button & PiP must update SYNCHRONOUSLY before slow 120ms network signaling resolves, with 0 innerHTML rebuilds!
  slowSignalResolved = false;
  const camPromise = ctx.CadVoiceCall.toggleGroupCamera(grp.id);
  assert.equal(slowSignalResolved, false, "Network signal is still in-flight");
  assert.equal(groupBtns.cam.classList.contains("is-active"), false, "Camera button must update optimistically at 0ms");
  assert.equal(pipEl.style.opacity, "0", "Admin PiP must hide immediately at 0ms without tearing down <video>");
  assert.equal(innerHtmlWrites, writesBeforeToggles, "Camera toggle inside video group must NOT rebuild innerHTML");
  await camPromise;

  await ctx.CadVoiceCall.endAdminCall(null);
});

test("Admin CAD dims & disables Call buttons while user is called, blocks double-call, and re-enables on hangup", async () => {
  const mkBtn = (uid, mode) => {
    const cls = new Set();
    const attrs = { "data-user-id": uid, "data-call-mode": mode, "data-call-base-disabled": "false", "data-call-default-title": `Call ${mode}` };
    return {
      disabled: false,
      title: `Call ${mode}`,
      getAttribute: (k) => attrs[k] ?? null,
      setAttribute: (k, v) => { attrs[k] = String(v); },
      removeAttribute: (k) => { delete attrs[k]; },
      classList: {
        add: (c) => cls.add(c),
        remove: (c) => cls.delete(c),
        toggle: (c, f) => (f ? cls.add(c) : cls.delete(c)),
        contains: (c) => cls.has(c),
      },
      _attrs: attrs,
    };
  };
  const btnVoiceBudi = mkBtn("usr_budi_dim", "voice");
  const btnVideoBudi = mkBtn("usr_budi_dim", "video");
  const btnVoiceOther = mkBtn("usr_other_ok", "voice");
  const overlayEl = { id: "cad-active-call-overlay", innerHTML: "", querySelectorAll: () => [], querySelector: () => null };
  const fakeDoc = {
    getElementById: (id) => (id === "cad-active-call-overlay" ? overlayEl : null),
    createElement: () => overlayEl,
    body: { appendChild: () => {} },
    querySelectorAll: (sel) => (sel === "[data-call-mode][data-user-id]" ? [btnVoiceBudi, btnVideoBudi, btnVoiceOther] : []),
  };
  class FakeTrack { constructor(kind) { this.kind = kind; this.enabled = true; this.readyState = "live"; } stop() { this.readyState = "ended"; } clone() { return new FakeTrack(this.kind); } }
  class FakeStream { constructor(t = []) { this._t = t; } getTracks() { return this._t; } getAudioTracks() { return this._t.filter((x) => x.kind === "audio"); } getVideoTracks() { return this._t.filter((x) => x.kind === "video"); } }
  const ctx = loadVm([
    "web/src/core/sanitize.js",
    "web/src/cad/calls/cad_call_media.js",
    "web/src/cad/calls/cad_call_renegotiate.js",
    "web/src/cad/calls/cad_call_livekit.js",
    "web/src/cad/calls/cad_call_group_ops.js",
    "web/src/cad/calls/cad_call_stage_view.js",
    "web/src/cad/calls/cad_call_lego_drag.js",
    "web/src/cad/calls/cad_call_lego_store.js",
    "web/src/cad/calls/cad_call_ui.js",
    "web/src/cad/calls/cad_voice_call.js",
  ], {
    document: fakeDoc,
    MediaStream: FakeStream,
    navigator: { mediaDevices: { getUserMedia: async () => new FakeStream([new FakeTrack("audio")]) } },
    showToast: () => {},
    ApiBridge: { sendCallSignal: async () => ({ delivered: true }), clearCallSignals: async () => ({ cleared: true }) },
  });

  const first = await ctx.CadVoiceCall.startAdminCall({ incidentId: "INC-1", resolved: { user_id: "usr_budi_dim", display_name: "Budi" }, mode: "voice" });
  assert.equal(first.status, "launched");
  assert.equal(ctx.CadVoiceCall.isUserBeingCalled("usr_budi_dim"), true);
  assert.equal(btnVoiceBudi.disabled, true);
  assert.equal(btnVideoBudi.disabled, true);
  assert.equal(btnVoiceBudi.classList.contains("is-call-active-dimmed"), true);
  assert.equal(btnVoiceOther.disabled, false);

  // Double-call attempt while Budi is already called MUST be rejected!
  const dup = await ctx.CadVoiceCall.startAdminCall({ incidentId: "INC-1", resolved: { user_id: "usr_budi_dim", display_name: "Budi" }, mode: "video" });
  assert.equal(dup.status, "alreadyCalling");
  assert.equal(ctx.CadVoiceCall.getSessions().length, 1);

  // Hang up -> buttons immediately become bright & tappable again
  await ctx.CadVoiceCall.endAdminCall(first.callId, "hangup");
  assert.equal(ctx.CadVoiceCall.isUserBeingCalled("usr_budi_dim"), false);
  assert.equal(btnVoiceBudi.disabled, false);
  assert.equal(btnVideoBudi.disabled, false);
  assert.equal(btnVoiceBudi.classList.contains("is-call-active-dimmed"), false);
});
