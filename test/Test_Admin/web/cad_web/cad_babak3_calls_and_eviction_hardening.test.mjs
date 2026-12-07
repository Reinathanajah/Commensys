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

class FakeTrack {
  constructor(kind, enabled = true) {
    this.kind = kind;
    this.enabled = enabled;
    this.readyState = "live";
  }
  clone() {
    // Mirror W3C spec: clone inherits source track.enabled state!
    return new FakeTrack(this.kind, this.enabled);
  }
  stop() {
    this.readyState = "ended";
  }
}

class FakeStream {
  constructor(tracks = []) { this._tracks = [...tracks]; }
  getTracks() { return [...this._tracks]; }
  getAudioTracks() { return this._tracks.filter((t) => t.kind === "audio"); }
  getVideoTracks() { return this._tracks.filter((t) => t.kind === "video"); }
  addTrack(t) { this._tracks.push(t); }
}

test("cloneStreamForPeer resets enabled=true on cloned tracks so muted Block A never silences Block B", () => {
  const ctx = loadVm(["web/src/cad/calls/cad_call_media.js"], { MediaStream: FakeStream });
  const mutedAudio = new FakeTrack("audio", false);
  const offVideo = new FakeTrack("video", false);
  const srcStream = new FakeStream([mutedAudio, offVideo]);

  const cloned = ctx.CadCallMedia.cloneStreamForPeer(srcStream, "video");
  assert.ok(cloned);
  assert.equal(cloned.getAudioTracks()[0].enabled, true, "Cloned audio track must start enabled even if source was muted");
  assert.equal(cloned.getVideoTracks()[0].enabled, true, "Cloned video track must start enabled even if source cam was off");
  assert.equal(mutedAudio.enabled, false, "Source muted audio track must remain muted");
  assert.equal(offVideo.enabled, false, "Source disabled video track must remain off");
});

test("reIsolateDetachedSession upgrades P2P video when unplugging a LiveKit-upgraded video call without video sender", async () => {
  const renegCalls = [];
  const ctx = loadVm(["web/src/cad/calls/cad_call_media.js", "web/src/cad/calls/cad_call_group_ops.js"], {
    MediaStream: FakeStream,
    CadCallRenegotiate: {
      upgradePeerToVideo: async (session) => {
        renegCalls.push(session.callId);
        return true;
      },
    },
  });

  const audioTrack = new FakeTrack("audio", true);
  const videoTrack = new FakeTrack("video", true);
  const session = {
    callId: "call_lk_det",
    mode: "video",
    muted: false,
    camOff: false,
    localStream: new FakeStream([audioTrack]),
    pc: {
      signalingState: "stable",
      getSenders: () => [{ track: audioTrack, replaceTrack: async () => {} }],
    },
  };

  await ctx.CadCallGroupOps.reIsolateDetachedSession(
    session,
    async () => ({ stream: new FakeStream([new FakeTrack("audio"), videoTrack]), hasVideo: true }),
    () => {},
    { sendSignal: async () => {}, persistMedia: async () => {} },
  );

  assert.deepEqual(renegCalls, ["call_lk_det"], "Must renegotiate P2P video when no video sender exists after LiveKit unplug");
});

test("CadCallRenegotiate.syncRemoteReceivers accumulates remote video without overwriting audio track", () => {
  const ctx = loadVm(["web/src/cad/calls/cad_call_media.js", "web/src/cad/calls/cad_call_renegotiate.js"], {
    MediaStream: FakeStream,
  });
  const audioTr = new FakeTrack("audio", true);
  const videoTr = new FakeTrack("video", true);
  const session = {
    mode: "video",
    remoteStream: new FakeStream([audioTr]),
    hasRemoteVideo: false,
    remoteCamOff: true,
    pc: { getReceivers: () => [{ track: audioTr }, { track: videoTr }] },
  };
  const ok = ctx.CadCallRenegotiate.syncRemoteReceivers(session);
  assert.equal(ok, true);
  assert.equal(session.hasRemoteVideo, true);
  assert.equal(session.remoteStream.getAudioTracks().length, 1, "Audio track must be preserved");
  assert.equal(session.remoteStream.getVideoTracks().length, 1, "Remote video track must be attached from receivers");
});

test("CadCallLiveKit.joinGroupRoom reconciles mute & camera state when re-joining an already connected room", async () => {
  const actions = [];
  class FakeRoom {
    constructor() {
      this.state = "connected";
      this.remoteParticipants = new Map();
      this.localParticipant = {
        publishTrack: async (tr) => {
          actions.push(`publish:${tr.kind}`);
          return {
            mute: async () => actions.push(`mute:${tr.kind}`),
            unmute: async () => actions.push(`unmute:${tr.kind}`),
          };
        },
        setMicrophoneEnabled: async (en) => actions.push(`mic:${en}`),
      };
    }
    on() {}
    async connect() {}
    async disconnect() {}
  }

  const ctx = loadVm(["web/src/cad/calls/cad_call_livekit.js"], {
    MediaStream: FakeStream,
    LivekitClient: { Room: FakeRoom, RoomEvent: {}, Track: { Source: { Microphone: "microphone", Camera: "camera" } } },
  });

  const stream = new FakeStream([new FakeTrack("audio"), new FakeTrack("video")]);
  const cfg = { configured: true, url: "wss://lk.test", token: "tok", roomName: "room_1" };
  await ctx.CadCallLiveKit.joinGroupRoom("g1", cfg, { localStream: stream, muted: false, camOff: true });
  assert.deepEqual(actions, ["publish:audio"]);

  // Re-join same connected room after group switches to video & muted
  await ctx.CadCallLiveKit.joinGroupRoom("g1", cfg, { localStream: stream, muted: true, camOff: false });
  assert.ok(actions.includes("mute:audio"), "Re-join must sync muted=true on existing LiveKit room");
  assert.ok(actions.includes("publish:video"), "Re-join must publish video track when camOff flips false");
  await ctx.CadCallLiveKit.leaveGroupRoom("g1");
});

test("All 4 CAD Account Box delete handlers invoke CadDirectMessageBindings.clearDirectMessageIfUser immediately", () => {
  const files = [
    "web/src/cad/bindings/cad_reporter_delete_action.js",
    "web/src/cad/users/cad_find_user_bindings.js",
    "web/src/cad/bindings/cad_ticket_volunteers_bindings.js",
    "web/src/cad/moderation/moderation_bindings.js",
  ];
  for (const rel of files) {
    const src = fs.readFileSync(path.join(ROOT, rel), "utf8");
    assert.ok(
      src.includes("CadDirectMessageBindings?.clearDirectMessageIfUser?.("),
      `${rel} must clear Direct Message target immediately on user delete`,
    );
  }
});

test("CadCallRenegotiate acts as RFC 8829 impolite peer during glare and preserves local video on stable answer", async () => {
  const ctx = loadVm(["web/src/cad/calls/cad_call_media.js", "web/src/cad/calls/cad_call_renegotiate.js"], {
    MediaStream: FakeStream,
  });
  let rollbacks = 0;
  let answers = 0;
  let replacedVideo = false;
  const localVid = new FakeTrack("video", true);
  const pc = {
    signalingState: "have-local-offer",
    setLocalDescription: async (d) => {
      if (d?.type === "rollback") rollbacks += 1;
    },
    setRemoteDescription: async () => {},
    createAnswer: async () => {
      answers += 1;
      return { type: "answer", sdp: "v=0\r\nm=video" };
    },
    getSenders: () => [],
    getTransceivers: () => [{
      receiver: { track: { kind: "video" } },
      sender: {
        replaceTrack: () => { replacedVideo = true; },
        setStreams: () => {},
      },
    }],
    getReceivers: () => [],
  };
  const session = {
    callId: "call_glare",
    mode: "video",
    camOff: false,
    localStream: new FakeStream([localVid]),
    pc,
  };

  // Colliding offer while CAD is have-local-offer MUST be ignored without rollback
  await ctx.CadCallRenegotiate.handleRenegotiateOffer(session, { sdp: { type: "offer", sdp: "v=0\r\no=peer" } });
  assert.equal(rollbacks, 0, "Impolite CAD must not rollback its own pending offer on glare");
  assert.equal(answers, 0, "Impolite CAD must ignore colliding offer while have-local-offer");

  // Once stable, same offer is accepted cleanly and CAD re-attaches local video before createAnswer
  pc.signalingState = "stable";
  await ctx.CadCallRenegotiate.handleRenegotiateOffer(session, { sdp: { type: "offer", sdp: "v=0\r\no=peer" } });
  assert.equal(answers, 1, "Stable CAD must accept renegotiate_offer after glare resolves");
  assert.equal(replacedVideo, true, "CAD must preserve local video sender before answering");
});

test("CadVoiceCall monotonic cam_state seq prevents stale HTTP cam_state=false from overriding newer DC cam_state=true", async () => {
  const ctx = loadVm(
    [
      "web/src/cad/calls/cad_call_media.js",
      "web/src/cad/calls/cad_call_renegotiate.js",
      "web/src/cad/calls/cad_call_lego_store.js",
      "web/src/cad/calls/cad_voice_call.js",
    ],
    {
      MediaStream: FakeStream,
      ApiBridge: {
        sendCallSignal: async () => ({ ok: true }),
      },
    },
  );
  const launched = await ctx.CadVoiceCall.startAdminCall({
    incidentId: "INC-1",
    resolved: { user_id: "usr_target", display_name: "Target" },
    mode: "voice",
  });
  const s = ctx.CadVoiceCall.getSessions().find((x) => x.callId === launched.callId);
  assert.ok(s);
  await ctx.CadVoiceCall.handleIncomingSignalPacket({
    call_id: launched.callId,
    signal_type: "cam_state",
    payload: { enabled: true, seq: 2000 },
  });
  assert.equal(s.remoteCamOff, false);
  // Stale delayed HTTP packet with lower seq must be ignored
  await ctx.CadVoiceCall.handleIncomingSignalPacket({
    call_id: launched.callId,
    signal_type: "cam_state",
    payload: { enabled: false, seq: 1000 },
  });
  assert.equal(s.remoteCamOff, false, "Stale HTTP cam_state=false must not overwrite newer cam_state=true");
  // Newer explicit camera-off packet MUST still apply
  await ctx.CadVoiceCall.handleIncomingSignalPacket({
    call_id: launched.callId,
    signal_type: "cam_state",
    payload: { enabled: false, seq: 3000 },
  });
  assert.equal(s.remoteCamOff, true);
  await ctx.CadVoiceCall.endAdminCall(launched.callId, null);
});

