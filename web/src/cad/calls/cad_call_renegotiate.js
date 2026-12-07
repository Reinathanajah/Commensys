/** Kalceria-proven In-Place Voice -> Video SDP Renegotiation Helper for Admin CAD Calls. */
(function (root) {
  const _warn = (tag, err) => console.warn?.(`[CADRenegotiate:${tag}]`, err?.message || err);
  const _media = () => root.CadCallMedia || (typeof require === "function" ? require("./cad_call_media.js") : null);

  function _sendDc(s, obj) {
    try {
      if (s?.dc && (!s.dc.readyState || s.dc.readyState === "open")) {
        s.dc.send?.(JSON.stringify(obj));
      }
    } catch (err) {
      _warn("dc", err);
    }
  }

  function _attachOrReplaceVideoSender(pc, videoTrack, localStream) {
    if (!pc || !videoTrack) return false;
    const senders = typeof pc.getSenders === "function" ? pc.getSenders() : [];
    const existing = senders.find((sn) => sn?.track?.kind === "video");
    if (existing && typeof existing.replaceTrack === "function") {
      existing.replaceTrack(videoTrack);
      return true;
    }
    const transceivers = typeof pc.getTransceivers === "function" ? pc.getTransceivers() : [];
    const videoTr = transceivers.find((tr) => tr?.receiver?.track?.kind === "video");
    if (videoTr?.sender && typeof videoTr.sender.replaceTrack === "function") {
      try { videoTr.direction = "sendrecv"; } catch (_) { /* readonly on some mocks */ }
      videoTr.sender.replaceTrack(videoTrack);
      try { if (localStream) videoTr.sender.setStreams?.(localStream); } catch (_) { /* optional API */ }
      return true;
    }
    if (typeof pc.addTrack === "function") {
      pc.addTrack(videoTrack, localStream);
      return true;
    }
    return false;
  }

  async function _ensurePeerVideoTracks(s) {
    let vTracks = (s.localStream?.getVideoTracks?.() || []).filter((t) => t.readyState !== "ended");
    if (!vTracks.length) {
      const nt = await _media()?.acquireVideoOnlyTrack?.();
      if (nt) {
        if (!s.localStream && typeof root.MediaStream === "function") s.localStream = new root.MediaStream();
        s.localStream?.addTrack?.(nt);
        _attachOrReplaceVideoSender(s.pc, nt, s.localStream);
        vTracks = [nt];
        s.hasLocalVideo = true;
      }
    }
    return vTracks;
  }

  async function _sendRenegotiateOffer(s, sendSignal) {
    if (!s.pc || typeof s.pc.createOffer !== "function") return;
    try {
      if (s.pc.signalingState && s.pc.signalingState !== "stable") {
        await s.pc.setLocalDescription({ type: "rollback" }).catch(() => {});
      }
      const offer = await s.pc.createOffer();
      await s.pc.setLocalDescription(offer);
      const sdpObj = { type: offer.type || "offer", sdp: offer.sdp || "" };
      _sendDc(s, { type: "renegotiate_offer", sdp: sdpObj, mediaType: "video" });
      await sendSignal?.(s, "renegotiate_offer", { sdp: sdpObj, mediaType: "video" }).catch((err) => _warn("sigOffer", err));
    } catch (err) {
      _warn("createOffer", err);
    }
  }

  async function upgradePeerToVideo(s, { sendSignal, persistMedia, onRender } = {}) {
    if (!s || s._upgradingVideo) return false;
    s._upgradingVideo = true;
    try {
      const wasVoice = s.mode !== "video";
      s.mode = "video";
      if (s.phase === "ringingOut") s.statusText = "Memanggil Video...";
      s.camOff = false;
      onRender?.();
      const vTracks = await _ensurePeerVideoTracks(s);
      s.camOff = !vTracks.length;
      for (const tr of vTracks) tr.enabled = !s.camOff;
      onRender?.();
      _sendDc(s, { type: "cam_state", enabled: !s.camOff });
      await Promise.allSettled([
        (wasVoice || vTracks.length > 0) ? _sendRenegotiateOffer(s, sendSignal) : Promise.resolve(),
        Promise.resolve(sendSignal?.(s, "cam_state", { enabled: !s.camOff, mediaType: "video" })).catch((err) => _warn("camState", err)),
        Promise.resolve(persistMedia?.(s.callId, "video")).catch((err) => _warn("persist", err)),
      ]);
      return !s.camOff;
    } finally {
      s._upgradingVideo = false;
    }
  }

  function _appendTrackIfAbsent(st, tr) {
    if (st && typeof st.getTracks === "function" && typeof st.addTrack === "function") {
      if (!st.getTracks().includes(tr)) st.addTrack(tr);
    }
  }

  function _bindVideoUnmute(s, st, tr, onRender) {
    if (!tr || tr.kind !== "video" || tr.__cadUnmuteBound) return;
    tr.__cadUnmuteBound = true;
    tr.onunmute = () => {
      _appendTrackIfAbsent(st, tr);
      s.remoteStream = st || s.remoteStream;
      s.hasRemoteVideo = true;
      s.remoteCamOff = false;
      onRender?.();
    };
  }

  function _collectRemoteTrack(s, st, tr, onRender) {
    if (!tr || tr.readyState === "ended") return false;
    if (tr.kind === "video") _bindVideoUnmute(s, st, tr, onRender);
    if (tr.kind === "video" && tr.muted) return false;
    _appendTrackIfAbsent(st, tr);
    return tr.kind === "video";
  }

  function syncRemoteReceivers(s, { incomingStream = null, incomingTrack = null, onRender = null } = {}) {
    if (!s) return false;
    let st = s.remoteStream;
    if (!st && typeof root.MediaStream === "function") st = new root.MediaStream();
    if (!st) st = incomingStream;
    let sawLiveVideo = false;
    for (const tr of incomingStream?.getTracks?.() || []) {
      if (_collectRemoteTrack(s, st, tr, onRender)) sawLiveVideo = true;
    }
    if (incomingTrack && _collectRemoteTrack(s, st, incomingTrack, onRender)) sawLiveVideo = true;
    for (const rx of s.pc?.getReceivers?.() || []) {
      const tr = rx?.track;
      if (tr && tr.readyState === "live" && _collectRemoteTrack(s, st, tr, onRender)) sawLiveVideo = true;
    }
    if (st) s.remoteStream = st;
    const hasStreamVid = (st?.getVideoTracks?.() || []).some((t) => t.readyState === "live" && !t.muted);
    if (sawLiveVideo || hasStreamVid) s.hasRemoteVideo = true;
    return Boolean(s.hasRemoteVideo);
  }

  async function handleRenegotiateOffer(s, payload, { sendSignal, flushIce, persistMedia, onRender } = {}) {
    if (!s || !payload?.sdp) return;
    // RFC 8829 Perfect Negotiation: CAD is the impolite peer during renegotiation glare so its offer completes without dropping local video.
    if (s.pc?.signalingState === "have-local-offer") return;
    const rawSdp = String(payload.sdp.sdp || "");
    if (rawSdp && s._lastRenegOfferSdp === rawSdp) return;
    s._lastRenegOfferSdp = rawSdp;
    s.mode = "video";
    if (s.pc && typeof s.pc.setRemoteDescription === "function") {
      try {
        if (s.pc.signalingState && s.pc.signalingState !== "stable") {
          await s.pc.setLocalDescription({ type: "rollback" }).catch(() => {});
        }
        await s.pc.setRemoteDescription(payload.sdp);
        await flushIce?.(s);
        if (!s.camOff) {
          const liveVid = (s.localStream?.getVideoTracks?.() || []).find((t) => t.readyState === "live");
          if (liveVid) _attachOrReplaceVideoSender(s.pc, liveVid, s.localStream);
        }
        const answer = await s.pc.createAnswer();
        await s.pc.setLocalDescription(answer);
        syncRemoteReceivers(s, { onRender });
        const ansObj = { type: answer.type || "answer", sdp: answer.sdp || "" };
        _sendDc(s, { type: "renegotiate_answer", sdp: ansObj, mediaType: "video" });
        await sendSignal?.(s, "renegotiate_answer", { sdp: ansObj, mediaType: "video" }).catch((err) => _warn("sigAns", err));
      } catch (err) {
        _warn("acceptOffer", err);
      }
    }
    await persistMedia?.(s.callId, "video")?.catch?.((err) => _warn("persist", err));
    onRender?.();
  }

  async function handleRenegotiateAnswer(s, payload, { flushIce, onRender } = {}) {
    if (!s || !payload?.sdp || !s.pc?.setRemoteDescription) return;
    const rawSdp = String(payload.sdp.sdp || "");
    if (rawSdp && s._lastRenegAnsSdp === rawSdp) return;
    try {
      if (!s.pc.signalingState || s.pc.signalingState === "have-local-offer") {
        s._lastRenegAnsSdp = rawSdp;
        await s.pc.setRemoteDescription(payload.sdp);
        await flushIce?.(s);
        syncRemoteReceivers(s, { onRender });
      }
    } catch (err) {
      _warn("setAnswer", err);
    }
  }

  function applyRemoteCamState(s, enabled, seq = 0, onRender = null) {
    if (!s) return false;
    const nSeq = Number(seq || 0);
    if (nSeq > 0) {
      if (nSeq < (s._remoteCamSeq || 0)) return false;
      s._remoteCamSeq = nSeq;
    }
    if (enabled) {
      if (s.mode !== "video") s.mode = "video";
      syncRemoteReceivers(s, { onRender });
    }
    s.remoteCamOff = !enabled;
    onRender?.();
    return true;
  }

  function applyRemoteMediaMode(s, payload, onRender = null) {
    if (!s) return;
    s.mode = String(payload?.mediaType || payload?.media_type || "").toLowerCase() === "video" ? "video" : "voice";
    if (s.phase === "ringingOut") s.statusText = s.mode === "video" ? "Memanggil Video..." : "Memanggil Suara...";
    if (s.mode === "voice") {
      s.camOff = true;
      s.remoteCamOff = true;
      s.hasRemoteVideo = false;
    }
    onRender?.();
  }

  const api = {
    upgradePeerToVideo, handleRenegotiateOffer, handleRenegotiateAnswer,
    syncRemoteReceivers, applyRemoteCamState, applyRemoteMediaMode,
  };
  root.CadCallRenegotiate = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

