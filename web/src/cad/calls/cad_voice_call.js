/** Admin CAD Top-Layer Multi-User WebRTC & LiveKit SFU Lego Call Controller ("Commenmin"). */
(function (root) {
  const _sessions = new Map();
  const _groups = new Map();
  let _pollTimer = null;
  let _lastMs = 0;

  const _tok = (p) => `${p}_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 8)}`;
  const _ui = () => root.CadCallUi || (typeof require === "function" ? require("./cad_call_ui.js") : null);
  const _media = () => root.CadCallMedia || (typeof require === "function" ? require("./cad_call_media.js") : null);
  const _lego = () => root.CadCallLegoStore || (typeof require === "function" ? require("./cad_call_lego_store.js") : null);
  const _reneg = () => root.CadCallRenegotiate || (typeof require === "function" ? require("./cad_call_renegotiate.js") : null);
  const _lk = () => root.CadCallLiveKit || (typeof require === "function" ? require("./cad_call_livekit.js") : null);
  const _gops = () => root.CadCallGroupOps || (typeof require === "function" ? require("./cad_call_group_ops.js") : null);
  const _warn = (tag, err) => console.warn?.(`[CADCall:${tag}]`, err?.message || err);

  function _handlers() {
    return {
      onToggleMute: toggleMute, onToggleCamera: toggleCamera, onToggleSpeaker: toggleSpeaker,
      onHangup: (cid) => endAdminCall(cid, "hangup"), onGroupMute: toggleGroupMute,
      onGroupCamera: toggleGroupCamera, onGroupSpeaker: toggleGroupSpeaker,
      onGroupHangup: (gid) => endGroupCall(gid, "hangup"), onPopOut: popOutCall,
      onUnplug: unplugCallFromGroup, onMoveEntity: moveFloatingEntity, onLegoDrop: groupCalls,
      onPermGrant: _retryPermission,
      onPermCancel: (cid) => { const s = _sessions.get(cid); if (s) { s.permPrompt = null; _render(); } },
    };
  }

  function isUserBeingCalled(uid) {
    const clean = String(uid || "").trim();
    return Boolean(clean && Array.from(_sessions.values()).some((s) => s.targetUserId === clean));
  }
  function getActiveCalledUserIds() {
    return Array.from(new Set(Array.from(_sessions.values()).map((s) => s.targetUserId).filter(Boolean)));
  }
  function _render() {
    const ui = _ui();
    if (ui?.renderWorkspace) ui.renderWorkspace(Array.from(_sessions.values()), Array.from(_groups.values()), _handlers());
    else ui?.renderCallCard?.(_sessions.values().next().value || null, _handlers());
    ui?.syncAccountCallButtons?.(getActiveCalledUserIds());
  }

  function _syncPollTimer() {
    if (_sessions.size > 0 && !_pollTimer) { _pollTimer = setInterval(_pollSignals, 850); _pollTimer?.unref?.(); }
    else if (_sessions.size === 0 && _pollTimer) { clearInterval(_pollTimer); _pollTimer = null; }
  }

  function _sendSignal(s, signalType, payload = {}) {
    if (!s || !root.ApiBridge?.sendCallSignal) return Promise.resolve(null);
    return root.ApiBridge.sendCallSignal(s.incidentId, s.targetUserId, { signalType, callId: s.callId, nonce: _tok("n"), mediaType: s.mode, payload });
  }
  function _persistMedia(sessionId, mediaType) {
    return (sessionId && root.ApiBridge?.updateCallSessionMedia) ? root.ApiBridge.updateCallSessionMedia(sessionId, mediaType) : Promise.resolve(null);
  }
  async function _flushIce(s) {
    if (!s?.pc?.remoteDescription) return;
    for (const c of s.pendingIce.splice(0)) { try { await s.pc.addIceCandidate(c); } catch (err) { _warn("iceFlush", err); } }
  }

  async function _applyAnswerPacket(s, p) {
    if (!p.sdp || !s.pc?.setRemoteDescription) return;
    if (s.pc.signalingState && s.pc.signalingState !== "have-local-offer") return;
    try { await s.pc.setRemoteDescription(p.sdp); await _flushIce(s); } catch (err) { _warn("answerSdp", err); }
    s.inAnotherCall = false;
    s.phase = "active";
    s.elapsedS = 0;
    s.statusText = "00:00";
    _render();
  }

  async function _applyCandidatePacket(s, p) {
    const cand = p.candidate || p;
    if (!cand || (!p.candidate && p.sdpMid === undefined)) return;
    if (s.pc?.remoteDescription) {
      try { await s.pc.addIceCandidate(cand); } catch (err) { _warn("iceAdd", err); }
    } else {
      s.pendingIce.push(cand);
    }
  }

  function _applyMediaSignal(s, t, p) {
    if (t === "cam_state") return _reneg()?.applyRemoteCamState?.(s, p.enabled === true, p.seq, _render);
    if (t === "media_mode") return _reneg()?.applyRemoteMediaMode?.(s, p, _render);
  }

  function _markInAnotherCall(s) {
    s.inAnotherCall = true;
    s.statusText = "Dalam panggilan lain...";
    root.showToast?.(`${s.targetName} sedang dalam panggilan lain (menunggu jawaban)...`, "info");
    _render();
  }

  async function handleIncomingSignalPacket(pkt) {
    const s = pkt?.call_id ? _sessions.get(pkt.call_id) : null;
    if (!s) return;
    if (Number(pkt.created_at_ms) > _lastMs) _lastMs = Number(pkt.created_at_ms);
    const t = pkt.signal_type;
    const p = pkt.payload || {};
    if (t === "answer") return _applyAnswerPacket(s, p);
    if (t === "candidate") return _applyCandidatePacket(s, p);
    if (t === "renegotiate_offer" && p.sdp) return _reneg()?.handleRenegotiateOffer?.(s, p, { sendSignal: _sendSignal, flushIce: _flushIce, persistMedia: _persistMedia, onRender: _render });
    if (t === "renegotiate_answer" && p.sdp) return _reneg()?.handleRenegotiateAnswer?.(s, p, { flushIce: _flushIce, onRender: _render });
    if (t === "cam_state" || t === "media_mode") return _applyMediaSignal(s, t, p);
    if (t === "busy") return _markInAnotherCall(s);
    if (t === "reject" || t === "hangup") {
      const msg = t === "reject" ? ((p.reason === "in_another_call" || s.inAnotherCall) ? `${s.targetName} sedang dalam panggilan lain.` : `${s.targetName} menolak panggilan.`) : `Panggilan dengan ${s.targetName} selesai.`;
      root.showToast?.(msg, "info");
      await _teardownSession(s.callId, null);
    }
  }

  async function _pollSignals() {
    if (!_sessions.size || !root.ApiBridge?.pollCallSignals) return;
    try {
      const res = await root.ApiBridge.pollCallSignals(_lastMs);
      for (const pkt of res?.signals || []) await handleIncomingSignalPacket(pkt);
    } catch (err) { _warn("poll", err); }
  }

  const _resolveSingle = (cid) => (cid && _sessions.has(cid)) ? _sessions.get(cid) : (_sessions.values().next().value || null);
  const _groupMembers = (gid) => (_groups.get(gid)?.callIds || []).map((id) => _sessions.get(id)).filter(Boolean);

  function toggleMute(callId) {
    const s = _resolveSingle(callId);
    if (!s || s.groupId) return;
    s.muted = !s.muted;
    _gops()?.setP2pAudioEnabled?.(s, !s.muted);
    _render();
  }

  function toggleSpeaker(callId) {
    const s = _resolveSingle(callId);
    if (!s || s.groupId) return;
    s.speakerOff = !s.speakerOff;
    _render();
  }

  async function _toggleStandaloneCamera(s, nextCamOff) {
    if (!s) return;
    const hasLiveVideo = (s.localStream?.getVideoTracks?.() || []).some((t) => t.readyState === "live");
    if (!nextCamOff && (s.mode !== "video" || !hasLiveVideo)) {
      await _reneg()?.upgradePeerToVideo?.(s, { sendSignal: _sendSignal, persistMedia: _persistMedia, onRender: _render });
      return;
    }
    s.camOff = Boolean(nextCamOff);
    for (const tr of s.localStream?.getVideoTracks?.() || []) tr.enabled = !s.camOff;
    _render();
    if (s.dc && (!s.dc.readyState || s.dc.readyState === "open")) {
      try { s.dc.send?.(JSON.stringify({ type: "cam_state", enabled: !s.camOff })); } catch (err) { _warn("dcCam", err); }
    }
    void _sendSignal(s, "cam_state", { enabled: !s.camOff }).catch((err) => _warn("sigCam", err));
  }

  async function toggleCamera(callId) {
    const s = _resolveSingle(callId);
    if (!s || s.groupId) return;
    await _toggleStandaloneCamera(s, !s.camOff);
  }

  function toggleGroupMute(gid) { _gops()?.toggleGroupMute?.(_groups, _groupMembers, gid, _render); }
  function toggleGroupSpeaker(gid) { _gops()?.toggleGroupSpeaker?.(_groups, _groupMembers, gid, _render); }
  function toggleGroupCamera(gid) {
    return _gops()?.toggleGroupCamera?.(_groups, _groupMembers, gid, {
      toggleStandaloneCamera: _toggleStandaloneCamera, sendSignal: _sendSignal, persistMedia: _persistMedia, onRender: _render,
    });
  }

  function _acquireOrCloneMedia(callMode) { return _gops()?.acquireOrCloneMedia?.(_sessions, callMode) || _media().acquireCallMedia(callMode); }

  function groupCalls(sourceEntityKey, targetEntityKey) {
    const srcGroupId = String(sourceEntityKey || "").startsWith("group:") ? String(sourceEntityKey).slice(6) : null;
    const g = _lego()?.groupCalls?.(_sessions, _groups, sourceEntityKey, targetEntityKey);
    if (g) {
      if (srcGroupId && srcGroupId !== g.id) void _lk()?.leaveGroupRoom?.(srcGroupId);
      _render();
      void _gops()?.syncGroupMergeWithBackend?.(g, _groupMembers, { sendSignal: _sendSignal, persistMedia: _persistMedia, onRender: _render });
    }
    return g;
  }

  function unplugCallFromGroup(callId, opts = {}) {
    const res = _lego()?.unplugCallFromGroup?.(_sessions, _groups, callId, opts);
    if (!res?.session) return null;
    const { session, previousGroup, dissolved } = res;
    _render();
    const reIsoDeps = { sendSignal: _sendSignal, persistMedia: _persistMedia };
    void _gops()?.reIsolateDetachedSession?.(session, _acquireOrCloneMedia, _render, reIsoDeps);
    for (const d of dissolved || []) {
      void _lk()?.leaveGroupRoom?.(d.group.id);
      _media()?.stopTracks?.(d.group.localStream);
      d.group.localStream = null;
      if (d.remainingSession) void _gops()?.reIsolateDetachedSession?.(d.remainingSession, _acquireOrCloneMedia, _render, reIsoDeps);
    }
    if (previousGroup?.mergedSessionId && root.ApiBridge?.splitCallSession) {
      const remIds = (_groups.get(previousGroup.id)?.callIds || []).slice();
      void root.ApiBridge.splitCallSession({
        mergedSessionId: previousGroup.mergedSessionId,
        detachedCallId: session.callId,
        detachedUserId: session.targetUserId,
        mediaType: session.mode,
        remainingCallIds: remIds,
      }).catch((err) => _warn("splitSync", err));
    }
    return session;
  }

  function _retryPermission(callId) { return _gops()?.retrySessionPermission?.(_resolveSingle(callId), _render); }

  async function _teardownSession(callId, sendType = "hangup") {
    const s = _sessions.get(callId);
    if (!s) return;
    s._tornDown = true;
    _sessions.delete(callId);
    const dissolved = _lego()?.pruneCallFromGroups?.(_sessions, _groups, callId) || [];
    for (const d of dissolved) {
      await _lk()?.leaveGroupRoom?.(d.group.id);
      _media()?.stopTracks?.(d.group.localStream);
      if (d.remainingSession) void _gops()?.reIsolateDetachedSession?.(d.remainingSession, _acquireOrCloneMedia, _render, { sendSignal: _sendSignal, persistMedia: _persistMedia });
    }
    if (s.dc && (!s.dc.readyState || s.dc.readyState === "open")) {
      try { s.dc.send?.(JSON.stringify({ type: "hangup" })); } catch (err) { _warn("dcHangup", err); }
    }
    try { s.dc?.close?.(); } catch (err) { _warn("dcClose", err); }
    _media()?.stopTracks?.(s.localStream);
    try { s.pc?.close?.(); } catch (err) { _warn("pcClose", err); }
    _syncPollTimer();
    _render();
    if (sendType) {
      try { await _sendSignal(s, sendType, {}); } catch (err) { _warn("sigEnd", err); }
      try { await root.ApiBridge?.clearCallSignals?.(s.callId); } catch (err) { _warn("sigClear", err); }
    }
  }

  async function endAdminCall(callIdOrSendType = "hangup", maybeSendType) {
    if (typeof callIdOrSendType === "string" && _sessions.has(callIdOrSendType)) {
      return _teardownSession(callIdOrSendType, maybeSendType === undefined ? "hangup" : maybeSendType);
    }
    const sendType = callIdOrSendType === undefined ? "hangup" : callIdOrSendType;
    await Promise.allSettled(Array.from(_sessions.keys()).map((id) => _teardownSession(id, sendType)));
  }

  async function endGroupCall(groupId, sendType = "hangup") {
    const g = _groups.get(groupId);
    if (!g) return;
    const ids = [...g.callIds];
    _groups.delete(groupId);
    await _lk()?.leaveGroupRoom?.(groupId);
    _media()?.stopTracks?.(g.localStream);
    await Promise.allSettled(ids.map((id) => _teardownSession(id, sendType)));
  }

  async function endCallsForUser(userId, { sendType = null } = {}) {
    const uid = String(userId || "").trim();
    if (!uid) return;
    const ids = Array.from(_sessions.values()).filter((s) => s.targetUserId === uid).map((s) => s.callId);
    await Promise.allSettled(ids.map((id) => _teardownSession(id, sendType)));
  }

  function popOutCall(callId, opts) { const s = _lego()?.popOutCall?.(_sessions, _groups, callId, opts); if (s) _render(); return s; }
  function moveFloatingEntity(entityKey, x, y) { _lego()?.moveFloatingEntity?.(_sessions, _groups, entityKey, x, y); }
  const _firstVal = (vals, fb) => { for (const v of vals) { if (v) return v; } return fb; };

  function _buildNewSession({ callId, incidentId, targetUserId, targetName, inc, resolved, callMode, acq }) {
    const pos = _lego()?.defaultFloatingPos?.(_sessions.size) || { x: 24, y: 24 };
    return {
      callId, incidentId, targetUserId, targetName,
      targetAvatarData: _firstVal([resolved?.avatar_data, resolved?.avatarData, inc?.reporterAvatarData], null),
      targetAvatarColor: _firstVal([resolved?.avatar_color, resolved?.avatarColor, inc?.reporterAvatarColor], "#1d4ed8"),
      mode: callMode, phase: "ringingOut", elapsedS: 0,
      statusText: callMode === "video" ? "Memanggil Video..." : "Memanggil Suara...",
      muted: false, speakerOff: false, camOff: callMode !== "video" || !acq.hasVideo, remoteCamOff: false,
      hasLocalVideo: Boolean(acq.hasVideo), hasRemoteVideo: false, syntheticAudio: Boolean(acq.synthetic),
      localStream: acq.stream || null, remoteStream: null, livekitRemoteStream: null,
      permPrompt: acq.denied ? acq.perm : null, pc: null, dc: null, pendingIce: [],
      anchor: null, placement: "floating", groupId: null, x: pos.x, y: pos.y, justPoppedOut: true,
    };
  }

  function _attachRemoteTrack(session, rem, tr) {
    if (_reneg()?.syncRemoteReceivers) _reneg().syncRemoteReceivers(session, { incomingStream: rem, incomingTrack: tr, onRender: _render });
    else { session.remoteStream = rem || session.remoteStream; if (tr?.kind === "video") session.hasRemoteVideo = true; }
    _render();
  }

  async function _connectSessionOffer(session, callMode) {
    const fetchIce = root.ApiBridge?.fetchCallIceConfig;
    const iceRes = typeof root.RTCPeerConnection === "function" && fetchIce
      ? await fetchIce().catch((err) => { _warn("iceCfg", err); return null; })
      : null;
    const peer = await _media().createPeerWithOffer({
      iceServers: iceRes?.iceServers, localStream: session.localStream, callMode,
      onIce: (c) => _sendSignal(session, "candidate", { candidate: c }).catch((err) => _warn("iceCand", err)),
      onTrack: (rem, tr) => _attachRemoteTrack(session, rem, tr),
      onCamState: (en, seq) => _reneg()?.applyRemoteCamState?.(session, en, seq, _render),
      onMediaMode: (m) => { session.mode = String(m?.mediaType || "").toLowerCase() === "video" ? "video" : "voice"; if (session.mode === "voice") { session.camOff = true; session.remoteCamOff = true; } _render(); },
      onHangup: () => void _teardownSession(session.callId, null),
      onRenegotiateOffer: (m) => void _reneg()?.handleRenegotiateOffer?.(session, m, { sendSignal: _sendSignal, flushIce: _flushIce, persistMedia: _persistMedia, onRender: _render }),
      onRenegotiateAnswer: (m) => void _reneg()?.handleRenegotiateAnswer?.(session, m, { flushIce: _flushIce, onRender: _render }),
    });
    session.pc = peer.pc;
    session.dc = peer.dc;
    const res = await _sendSignal(session, "offer", { sdp: peer.sdpOffer });
    if (res?.inAnotherCall || res?.callWaiting) _markInAnotherCall(session);
  }

  async function startAdminCall({ incidentId, inc, resolved, mode = "voice" }) {
    const callMode = String(mode || "voice").toLowerCase() === "video" ? "video" : "voice";
    const targetUserId = String(_firstVal([resolved?.user_id, resolved?.reporter_ref, inc?.reporterRef, inc?.reporter_ref], "")).trim();
    const targetName = String(_firstVal([resolved?.display_name, resolved?.reporter_name, inc?.reporterName], "Pelapor")).trim();
    if (!incidentId || !targetUserId) {
      root.showToast?.("Akun tujuan panggilan in-app tidak ditemukan.", "error");
      return { status: "missingTarget", feedbackMessage: "Akun tujuan tidak ditemukan." };
    }
    if (isUserBeingCalled(targetUserId)) {
      root.showToast?.(`${targetName} sedang dalam panggilan aktif. Akhiri panggilan terlebih dahulu.`, "info");
      return { status: "alreadyCalling", targetUserId, feedbackMessage: `${targetName} sudah sedang dipanggil.` };
    }
    const callId = _tok("call");
    const acq = await _acquireOrCloneMedia(callMode);
    const session = _buildNewSession({ callId, incidentId, targetUserId, targetName, inc, resolved, callMode, acq });
    _sessions.set(callId, session);
    _render();
    try {
      await _connectSessionOffer(session, callMode);
      _ui()?.startOutgoingTone?.();
      _syncPollTimer();
      root.showToast?.(`Memanggil ${targetName} sebagai Commenmin (In-App ${callMode === "video" ? "Video" : "Voice"} Call)...`, "info");
      return { status: "launched", mode: `in_app_${callMode}`, callerName: "Commenmin", targetUserId, callId, feedbackMessage: null };
    } catch (err) {
      const msg = err?.detail || err?.message || "Gagal memulai In-App Call.";
      root.showToast?.(msg, "error");
      await _teardownSession(callId, null);
      return { status: "failed", feedbackMessage: msg };
    }
  }

  const api = {
    startAdminCall, startAdminVoiceCall: startAdminCall, endAdminCall, endAdminVoiceCall: endAdminCall,
    endGroupCall, endCallsForUser, handleIncomingSignalPacket,
    toggleMute, toggleCamera, toggleSpeaker, toggleGroupMute, toggleGroupCamera, toggleGroupSpeaker,
    popOutCall, moveFloatingEntity, groupCalls, unplugCallFromGroup,
    isUserBeingCalled, getActiveCalledUserIds, syncDockedOverlays: _render,
    getSessions: () => Array.from(_sessions.values()), getGroups: () => Array.from(_groups.values()),
  };
  root.CadVoiceCall = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);
