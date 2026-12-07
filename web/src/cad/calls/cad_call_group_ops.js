/** Isolated Lego Group Controls, LiveKit Merge/Split Sync, & Track Re-Isolation Helpers. */
(function (root) {
  const _warn = (tag, err) => console.warn?.(`[CADGroupOps:${tag}]`, err?.message || err);
  const _media = () => root.CadCallMedia || (typeof require === "function" ? require("./cad_call_media.js") : null);
  const _lk = () => root.CadCallLiveKit || (typeof require === "function" ? require("./cad_call_livekit.js") : null);

  function setP2pAudioEnabled(s, enabled) {
    for (const tr of s?.localStream?.getAudioTracks?.() || []) tr.enabled = Boolean(enabled);
  }

  function pausePeerTracksForLiveKit(members, paused) {
    for (const s of members) {
      if (paused) {
        setP2pAudioEnabled(s, false);
        for (const tr of s.localStream?.getVideoTracks?.() || []) tr.enabled = false;
      } else {
        setP2pAudioEnabled(s, !s.muted);
        for (const tr of s.localStream?.getVideoTracks?.() || []) tr.enabled = !s.camOff;
      }
    }
  }

  function toggleGroupMute(groups, getMembers, groupId, onRender) {
    const g = groups.get(groupId);
    const members = getMembers(groupId);
    if (!g || !members.length) return;
    g.muted = !g.muted;
    for (const s of members) {
      s.muted = g.muted;
      if (g.transportMode !== "livekit") setP2pAudioEnabled(s, !g.muted);
    }
    _lk()?.setGroupMuted?.(groupId, g.muted);
    onRender?.();
  }

  function toggleGroupSpeaker(groups, getMembers, groupId, onRender) {
    const g = groups.get(groupId);
    const members = getMembers(groupId);
    if (!g || !members.length) return;
    g.speakerOff = !g.speakerOff;
    for (const s of members) s.speakerOff = g.speakerOff;
    onRender?.();
  }

  async function _ensureGroupVideoTrack(g) {
    let vTrack = (g.localStream?.getVideoTracks?.() || []).find((t) => t.readyState !== "ended") || null;
    if (!vTrack) {
      vTrack = await _media()?.acquireVideoOnlyTrack?.();
      if (vTrack) {
        if (!g.localStream && typeof root.MediaStream === "function") g.localStream = new root.MediaStream();
        g.localStream?.addTrack?.(vTrack);
      }
    }
    return vTrack;
  }

  function _sendDcMediaMode(s, mode, reason) {
    try {
      if (s?.dc && (!s.dc.readyState || s.dc.readyState === "open")) {
        s.dc.send?.(JSON.stringify({ type: "media_mode", mediaType: mode, autoEnableCamera: mode === "video", reason: reason || "" }));
      }
    } catch (err) {
      _warn("dcMode", err);
    }
  }

  function _syncRingingStatusText(s) {
    if (s && s.phase === "ringingOut") {
      s.statusText = s.mode === "video" ? "Memanggil Video..." : "Memanggil Suara...";
    }
  }

  async function _syncMembersCamera(g, members, nextOn, hasVideo, { toggleStandaloneCamera, sendSignal }) {
    await Promise.allSettled(
      members.map(async (s) => {
        if (nextOn) {
          s.mode = "video";
          _syncRingingStatusText(s);
        }
        s.camOff = !nextOn;
        if (hasVideo) s.hasLocalVideo = true;
        if (g.transportMode !== "livekit") {
          await toggleStandaloneCamera(s, !nextOn);
          return;
        }
        const tasks = [
          Promise.resolve(sendSignal(s, "cam_state", { enabled: nextOn, mediaType: g.mode })).catch((err) => _warn("grpCamSig", err)),
        ];
        if (nextOn) {
          _sendDcMediaMode(s, "video", "group_camera_enabled");
          tasks.push(
            Promise.resolve(sendSignal(s, "media_mode", { mediaType: "video", autoEnableCamera: true, groupId: g.id })).catch((err) => _warn("grpModeSig", err)),
          );
        }
        await Promise.allSettled(tasks);
      }),
    );
  }

  async function toggleGroupCamera(groups, getMembers, groupId, deps) {
    const g = groups.get(groupId);
    const members = getMembers(groupId);
    if (!g || !members.length) return;
    const nextOn = Boolean(g.camOff);
    g.camOff = !nextOn;
    if (nextOn) g.mode = "video";
    for (const s of members) {
      if (nextOn) {
        s.mode = "video";
        _syncRingingStatusText(s);
      }
      s.camOff = !nextOn;
    }
    for (const tr of g.localStream?.getVideoTracks?.() || []) tr.enabled = nextOn;
    deps.onRender?.();
    const hadVideo = (g.localStream?.getVideoTracks?.() || []).some((t) => t.readyState !== "ended");
    const vTrack = nextOn ? await _ensureGroupVideoTrack(g) : null;
    for (const tr of g.localStream?.getVideoTracks?.() || []) tr.enabled = nextOn;
    if (nextOn && vTrack && !hadVideo) deps.onRender?.();
    await Promise.allSettled([
      g.transportMode === "livekit" ? Promise.resolve(_lk()?.setGroupCamera?.(groupId, nextOn, vTrack)) : Promise.resolve(),
      _syncMembersCamera(g, members, nextOn, Boolean(vTrack), deps),
      (nextOn && g.mergedSessionId) ? Promise.resolve(deps.persistMedia(g.mergedSessionId, "video")).catch((err) => _warn("grpMedia", err)) : Promise.resolve(),
    ]);
    deps.onRender?.();
  }

  async function _enforceVoiceMerge(group, members, res, sendSignal) {
    for (const tr of group.localStream?.getVideoTracks?.() || []) tr.enabled = false;
    for (const s of members) {
      _syncRingingStatusText(s);
      for (const tr of s.localStream?.getVideoTracks?.() || []) tr.enabled = false;
    }
    const jobs = [];
    if (group.transportMode === "livekit") jobs.push(Promise.resolve(_lk()?.setGroupCamera?.(group.id, false, null)));
    for (const cid of res.downgradedIds || []) {
      const target = members.find((m) => m.callId === cid);
      if (!target) continue;
      _sendDcMediaMode(target, "voice", res.reason);
      jobs.push(Promise.resolve(sendSignal?.(target, "media_mode", { mediaType: "voice", reason: res.reason, groupId: group.id })).catch((err) => _warn("downSig", err)));
    }
    await Promise.allSettled(jobs);
  }

  async function _enforceVideoMerge(group, members, res, opts) {
    const jobs = [];
    if (!group.camOff && group.transportMode === "livekit") {
      jobs.push(_ensureGroupVideoTrack(group).then((vTrack) => _lk()?.setGroupCamera?.(group.id, true, vTrack)));
    }
    const reneg = root.CadCallRenegotiate || (typeof require === "function" ? require("./cad_call_renegotiate.js") : null);
    for (const cid of res.upgradedIds || []) {
      const target = members.find((m) => m.callId === cid);
      if (!target) continue;
      target.mode = "video";
      target.camOff = group.camOff;
      _syncRingingStatusText(target);
      _sendDcMediaMode(target, "video", res.reason);
      jobs.push(Promise.resolve(opts.sendSignal?.(target, "media_mode", { mediaType: "video", autoEnableCamera: true, reason: res.reason, groupId: group.id })).catch((err) => _warn("upSig", err)));
      if (group.transportMode !== "livekit" && !group.camOff && reneg?.upgradePeerToVideo) {
        jobs.push(reneg.upgradePeerToVideo(target, { sendSignal: opts.sendSignal, persistMedia: opts.persistMedia, onRender: opts.onRender }));
      } else if (opts.persistMedia) {
        jobs.push(Promise.resolve(opts.persistMedia(target.callId, "video")).catch((err) => _warn("upPersist", err)));
      }
    }
    await Promise.allSettled(jobs);
  }

  async function _enforceResolvedMergeMedia(group, members, opts) {
    const res = group.lastResolution || {};
    if (group.mode === "voice") await _enforceVoiceMerge(group, members, res, opts.sendSignal);
    else if (group.mode === "video") await _enforceVideoMerge(group, members, res, opts);
  }

  function _reconcileServerGroupMode(group, members, serverMode) {
    if (serverMode === group.mode) return;
    group.mode = serverMode;
    if (serverMode === "voice") group.camOff = true;
    for (const m of members) {
      m.mode = serverMode;
      _syncRingingStatusText(m);
      if (serverMode === "voice") {
        m.camOff = true;
        m.remoteCamOff = true;
        m.hasRemoteVideo = false;
      }
    }
  }

  async function _connectGroupLiveKit(group, members, livekitCfg, getMembers, onRender) {
    if (!livekitCfg?.configured || !livekitCfg?.token || !root.LivekitClient?.Room) return;
    if (!group.localStream) {
      const base = members.find((m) => m.localStream)?.localStream || null;
      group.localStream = base ? _media()?.cloneStreamForPeer?.(base, group.mode) : null;
    }
    const joined = await _lk()?.joinGroupRoom?.(group.id, livekitCfg, {
      localStream: group.localStream,
      muted: group.muted,
      camOff: group.mode !== "video" || group.camOff,
      onConnected: () => {
        group.transportMode = "livekit";
        onRender?.();
      },
      onRemoteMedia: (uid, info) => {
        const target = getMembers(group.id).find((m) => m.targetUserId === uid);
        if (!target) return;
        // Pause P2P tracks per individual participant only after that specific peer enters LiveKit so active peers never stall waiting for ringing peers.
        pausePeerTracksForLiveKit([target], true);
        target.livekitRemoteStream = info.stream;
        target.hasRemoteVideo = group.mode === "video" && Boolean(info.hasVideo);
        target.remoteCamOff = group.mode !== "video" || Boolean(info.remoteCamOff);
        target.inAnotherCall = false;
        if (target.phase !== "active") {
          target.phase = "active";
          target.statusText = "00:00";
        }
        onRender?.();
      },
    });
    if (joined) group.transportMode = "livekit";
  }

  function _notifyMergeResolution(group) {
    const r = group?.lastResolution?.reason;
    if (r === "conflict_default_voice" || r === "major_voice_majority") {
      root.showToast?.("Konflik Voice & Video di Lego: otomatis beralih ke Voice Call.", "info");
    } else if (r === "major_video_majority") {
      root.showToast?.("Mayoritas blok Lego adalah Video Call: peserta baru otomatis beralih ke Video Call.", "info");
    }
  }

  async function syncGroupMergeWithBackend(group, getMembers, onRenderOrOpts) {
    const opts = typeof onRenderOrOpts === "function" ? { onRender: onRenderOrOpts } : (onRenderOrOpts || {});
    if (!group) return;
    _notifyMergeResolution(group);
    const members = getMembers(group.id);
    if (members.length < 2) return;
    await _enforceResolvedMergeMedia(group, members, opts);
    if (!root.ApiBridge?.mergeCallSessions) return;
    try {
      const res = await root.ApiBridge.mergeCallSessions({
        groupId: group.id,
        sessionIds: members.map((m) => m.callId),
        mediaType: group.mode === "video" ? "video" : "voice",
        majorBlockSessionIds: group.lastResolution?.majorBlockSessionIds || [],
        participants: members.map((m) => ({
          callId: m.callId,
          userId: m.targetUserId,
          incidentId: m.incidentId,
          mediaType: group.lastResolution?.preMergeModes?.[m.callId] || m.mode,
        })),
      });
      if (!res?.session) return;
      group.mergedSessionId = res.session.id;
      group.livekitRoomName = res.session.room_name || null;
      _reconcileServerGroupMode(group, members, res.session.media_type === "video" ? "video" : "voice");
      await _connectGroupLiveKit(group, members, res.livekit, getMembers, opts.onRender);
      opts.onRender?.();
    } catch (err) {
      _warn("mergeSync", err);
    }
  }

  async function _replaceDetachedPeerSenders(session) {
    let hasVideoSender = false;
    if (!session.pc?.getSenders || session.pc.signalingState === "closed") return hasVideoSender;
    for (const sn of session.pc.getSenders()) {
      const kind = sn?.track?.kind;
      if (kind !== "audio" && kind !== "video") continue;
      if (kind === "video") hasVideoSender = true;
      const nextTr = kind === "video"
        ? session.localStream.getVideoTracks?.()[0]
        : session.localStream.getAudioTracks?.()[0];
      if (nextTr && typeof sn.replaceTrack === "function") {
        try { await sn.replaceTrack(nextTr); } catch (err) { _warn("replaceTrack", err); }
      }
    }
    return hasVideoSender;
  }

  async function reIsolateDetachedSession(session, acquireOrCloneMedia, onRender, deps = {}) {
    if (!session) return;
    session.livekitRemoteStream = null;
    const fresh = await acquireOrCloneMedia(session.mode);
    if (session._tornDown || session.pc?.signalingState === "closed") {
      if (fresh?.stream) _media()?.stopTracks?.(fresh.stream);
      return;
    }
    let hasVideoSender = false;
    if (fresh?.stream) {
      _media()?.stopTracks?.(session.localStream);
      session.localStream = fresh.stream;
      session.hasLocalVideo = Boolean(fresh.hasVideo);
      for (const tr of session.localStream.getAudioTracks?.() || []) tr.enabled = !session.muted;
      for (const tr of session.localStream.getVideoTracks?.() || []) tr.enabled = !session.camOff;
      hasVideoSender = await _replaceDetachedPeerSenders(session);
    }
    if (session.mode === "video" && !session.camOff && !hasVideoSender && session.pc?.signalingState !== "closed") {
      const reneg = root.CadCallRenegotiate || (typeof require === "function" ? require("./cad_call_renegotiate.js") : null);
      await reneg?.upgradePeerToVideo?.(session, {
        sendSignal: deps.sendSignal, persistMedia: deps.persistMedia, onRender,
      });
    }
    onRender?.();
  }

  function acquireOrCloneMedia(sessions, callMode) {
    return _media().acquireOrCloneMedia(sessions, callMode);
  }

  function retrySessionPermission(s, onRender) {
    return _media().retrySessionPermission(s, onRender);
  }

  const api = {
    setP2pAudioEnabled,
    pausePeerTracksForLiveKit,
    toggleGroupMute,
    toggleGroupSpeaker,
    toggleGroupCamera,
    syncGroupMergeWithBackend,
    reIsolateDetachedSession,
    acquireOrCloneMedia,
    retrySessionPermission,
  };
  root.CadCallGroupOps = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

