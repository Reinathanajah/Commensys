/** Browser Media Acquisition, Track Cloning, & Peer Offer Builder for Admin CAD Calls. */
(function (root) {
  function normalizeIceServers(rawList) {
    const out = [];
    for (const item of Array.isArray(rawList) ? rawList : []) {
      const urls = (Array.isArray(item?.urls) ? item.urls : [item?.urls])
        .flatMap((u) => String(u || "").split(/[\s,]+/))
        .filter((u) => /^turns?:|^stuns?:/i.test(u));
      if (urls.length) out.push({ ...item, urls });
    }
    return out.length ? out : [{ urls: ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"] }];
  }

  function silentFallbackStream() {
    try {
      const Ctor = root.AudioContext || root.webkitAudioContext;
      if (typeof Ctor === "function") {
        const ctx = new Ctor();
        const dst = ctx.createMediaStreamDestination();
        const osc = ctx.createOscillator();
        const g = ctx.createGain();
        g.gain.value = 0.00001;
        osc.connect(g);
        g.connect(dst);
        osc.start();
        return { stream: dst.stream, hasVideo: false, synthetic: true };
      }
    } catch (err) {
      console.debug?.("[CADCallMedia] Silent audio fallback skipped:", err?.message || err);
    }
    return { stream: null, hasVideo: false, synthetic: true };
  }

  const _sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

  async function acquireCallMedia(mode) {
    const md = root.navigator?.mediaDevices;
    if (!md?.getUserMedia) return silentFallbackStream();
    const audio = { echoCancellation: true, noiseSuppression: true, autoGainControl: true };
    if (mode === "video") {
      const attempts = [
        { facingMode: "user", width: { ideal: 1280 }, height: { ideal: 720 } },
        true,
        true,
      ];
      for (let i = 0; i < attempts.length; i += 1) {
        try {
          const s = await md.getUserMedia({ audio, video: attempts[i] });
          return { stream: s, hasVideo: s.getVideoTracks().length > 0 };
        } catch (err) {
          if (err?.name === "NotAllowedError" || err?.name === "PermissionDeniedError") return { denied: true, perm: "camera" };
          console.warn?.("[CADCallMedia] Video acquire retry:", err?.name || "", err?.message || err);
          if (i < attempts.length - 1) await _sleep(260);
        }
      }
    }
    try {
      const s = await md.getUserMedia({ audio, video: false });
      return { stream: s, hasVideo: false };
    } catch (err) {
      if (err?.name === "NotAllowedError" || err?.name === "PermissionDeniedError") return { denied: true, perm: "mic" };
      return silentFallbackStream();
    }
  }

  async function acquireVideoOnlyTrack() {
    const md = root.navigator?.mediaDevices;
    if (!md?.getUserMedia) return null;
    const attempts = [
      { facingMode: "user", width: { ideal: 1280 }, height: { ideal: 720 } },
      true,
      true,
    ];
    for (let i = 0; i < attempts.length; i += 1) {
      try {
        const vs = await md.getUserMedia({ video: attempts[i], audio: false });
        const tr = vs.getVideoTracks?.()[0] || null;
        if (tr) return tr;
      } catch (err) {
        console.warn?.("[CADCallMedia] Video-only track acquire retry:", err?.name || "", err?.message || err);
        if (i < attempts.length - 1) await _sleep(260);
      }
    }
    return null;
  }

  function cloneStreamForPeer(baseStream, mode) {
    if (!baseStream || typeof baseStream.getTracks !== "function") return null;
    const includeVideo = mode === "video";
    if (typeof root.MediaStream !== "function") return baseStream;
    const cloned = new root.MediaStream();
    for (const tr of baseStream.getTracks()) {
      if (tr.kind === "video" && !includeVideo) continue;
      if (tr.readyState === "ended") continue;
      const copy = typeof tr.clone === "function" ? tr.clone() : tr;
      copy.enabled = true;
      cloned.addTrack(copy);
    }
    return cloned.getTracks().length ? cloned : null;
  }

  function stopTracks(stream) {
    for (const tr of stream?.getTracks?.() || []) {
      try { tr.stop(); } catch (err) { console.debug?.("[CADCallMedia] Track stop ignored:", err?.message || err); }
    }
  }

  function _bindPeerDataChannel(dc, callbacks) {
    if (!dc) return;
    dc.onmessage = (ev) => {
      try {
        const m = JSON.parse(ev.data || "{}");
        if (m.type === "cam_state") callbacks.onCamState?.(m.enabled === true, Number(m.seq || 0));
        else if (m.type === "media_mode") callbacks.onMediaMode?.(m);
        else if (m.type === "hangup") callbacks.onHangup?.();
        else if (m.type === "renegotiate_offer" && m.sdp) callbacks.onRenegotiateOffer?.(m);
        else if (m.type === "renegotiate_answer" && m.sdp) callbacks.onRenegotiateAnswer?.(m);
      } catch (err) {
        console.warn?.("[CADCallMedia] Invalid DataChannel frame:", err?.message || err);
      }
    };
  }

  async function createPeerWithOffer(opts) {
    const { iceServers, localStream, callMode, onIce, onTrack } = opts;
    if (typeof root.RTCPeerConnection !== "function") {
      const vidLine = callMode === "video" ? "m=video 9 UDP/TLS/RTP/SAVPF 96\r\n" : "";
      return { pc: null, dc: null, sdpOffer: { type: "offer", sdp: `v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n${vidLine}` } };
    }
    const pc = new root.RTCPeerConnection({ iceServers: normalizeIceServers(iceServers) });
    pc.onicecandidate = (ev) => { if (ev?.candidate) onIce?.(ev.candidate.toJSON?.() || ev.candidate); };
    pc.ontrack = (ev) => onTrack?.(ev.streams?.[0] || null, ev.track || null);
    if (localStream) {
      for (const tr of localStream.getTracks()) pc.addTrack(tr, localStream);
    } else {
      pc.addTransceiver?.("audio", { direction: "recvonly" });
    }
    if (callMode === "video" && !(localStream?.getVideoTracks?.().length > 0)) {
      pc.addTransceiver?.("video", { direction: "recvonly" });
    }
    // Create DataChannel after media tracks so offer m-lines follow RFC 8829 order (audio, video, application).
    const dc = pc.createDataChannel?.("commensys-call", { ordered: true }) || null;
    _bindPeerDataChannel(dc, opts);
    const offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    return { pc, dc, sdpOffer: { type: offer.type || "offer", sdp: offer.sdp || "" } };
  }

  async function acquireOrCloneMedia(sessions, callMode) {
    let audioDonor = null;
    for (const existing of sessions.values()) {
      if (!existing.localStream || existing.syntheticAudio) continue;
      if (!audioDonor && (existing.localStream.getAudioTracks?.() || []).some((t) => t.readyState !== "ended")) {
        audioDonor = existing.localStream;
      }
      const hasVid = (existing.localStream.getVideoTracks?.() || []).some((t) => t.readyState !== "ended");
      if (callMode === "voice" || hasVid) {
        const cloned = cloneStreamForPeer(existing.localStream, callMode);
        if (cloned) return { stream: cloned, hasVideo: callMode === "video" && hasVid, synthetic: false };
      }
    }
    if (callMode === "video" && audioDonor) {
      const clonedAudio = cloneStreamForPeer(audioDonor, "voice");
      const vTrack = await acquireVideoOnlyTrack();
      if (clonedAudio && vTrack) {
        clonedAudio.addTrack?.(vTrack);
        return { stream: clonedAudio, hasVideo: true, synthetic: false };
      }
      if (clonedAudio) stopTracks(clonedAudio);
    }
    return acquireCallMedia(callMode);
  }

  async function retrySessionPermission(s, onRender) {
    if (!s) return;
    const acq = await acquireCallMedia(s.mode);
    if (acq.denied) { root.showToast?.("Izinkan mikrofon/kamera pada popup browser.", "info"); return; }
    s.permPrompt = null;
    s.syntheticAudio = Boolean(acq.synthetic);
    if (acq.stream) {
      stopTracks(s.localStream);
      s.localStream = acq.stream;
      s.hasLocalVideo = Boolean(acq.hasVideo);
      s.camOff = !acq.hasVideo;
      for (const tr of acq.stream.getTracks()) {
        try { s.pc?.addTrack?.(tr, acq.stream); } catch (err) { console.warn?.("[CADCallMedia] pcAddTrack:", err?.message || err); }
      }
    }
    onRender?.();
  }

  const mediaApi = {
    normalizeIceServers, silentFallbackStream, acquireCallMedia, acquireVideoOnlyTrack,
    cloneStreamForPeer, stopTracks, createPeerWithOffer, acquireOrCloneMedia, retrySessionPermission,
  };
  root.CadCallMedia = mediaApi;
  if (typeof module !== "undefined" && module.exports) module.exports = mediaApi;
})(typeof globalThis !== "undefined" ? globalThis : window);
