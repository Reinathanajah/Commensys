/** Per-Lego-Group Isolated LiveKit SFU Room Manager for 3..N Multi-Participant Calls. */
(function (root) {
  const _rooms = new Map();
  const _warn = (tag, err) => console.warn?.(`[CADLiveKit:${tag}]`, err?.message || err);

  let _lkLoadPromise = null;

  function _lk() {
    return root.LivekitClient || root.LiveKit || null;
  }

  async function _ensureLk() {
    const existing = _lk();
    if (existing?.Room) return existing;
    if (typeof document === "undefined") return null;
    if (!_lkLoadPromise) {
      _lkLoadPromise = new Promise((resolve) => {
        const el = document.createElement("script");
        el.src = "/assets/vendor/livekit-client.umd.min.js?v=20261121a";
        el.onload = () => resolve(_lk());
        el.onerror = () => resolve(null);
        document.head.appendChild(el);
      });
    }
    return _lkLoadPromise;
  }

  function _buildParticipantStream(remoteMap, identity) {
    let entry = remoteMap.get(identity);
    if (!entry) {
      const stream = typeof root.MediaStream === "function" ? new root.MediaStream() : null;
      entry = { stream, hasVideo: false, remoteCamOff: true };
      remoteMap.set(identity, entry);
    }
    return entry;
  }

  function _syncRemoteParticipant(entry, participant) {
    if (!entry?.stream) return;
    let liveVideo = false;
    for (const tr of entry.stream.getTracks?.() || []) {
      if (tr.readyState === "ended") entry.stream.removeTrack(tr);
    }
    const pubs = participant?.trackPublications ? Array.from(participant.trackPublications.values()) : [];
    for (const pub of pubs) {
      const mediaTrack = pub?.track?.mediaStreamTrack;
      if (!mediaTrack || mediaTrack.readyState === "ended") continue;
      if (!entry.stream.getTracks().includes(mediaTrack)) entry.stream.addTrack(mediaTrack);
      if (mediaTrack.kind === "video" && !pub.isMuted) liveVideo = true;
    }
    entry.hasVideo = liveVideo || entry.stream.getVideoTracks().length > 0;
    entry.remoteCamOff = !liveVideo;
  }

  async function _publishLocalTracks(entry, LK) {
    const room = entry.room;
    const stream = entry.localStream;
    if (!room?.localParticipant || !stream) return;
    const audioTrack = stream.getAudioTracks?.()[0];
    if (audioTrack && audioTrack.readyState !== "ended") {
      try {
        audioTrack.enabled = !entry.muted;
        const pub = await room.localParticipant.publishTrack(audioTrack, {
          source: LK.Track?.Source?.Microphone || "microphone",
        });
        entry.audioPub = pub;
        if (entry.muted) await pub?.mute?.().catch(() => {});
      } catch (err) {
        _warn("pubAudio", err);
      }
    }
    const videoTrack = stream.getVideoTracks?.()[0];
    if (videoTrack && videoTrack.readyState !== "ended" && !entry.camOff) {
      try {
        videoTrack.enabled = true;
        const pub = await room.localParticipant.publishTrack(videoTrack, {
          source: LK.Track?.Source?.Camera || "camera",
        });
        entry.videoPub = pub;
      } catch (err) {
        _warn("pubVideo", err);
      }
    }
  }

  function _bindRoomListeners(entry, LK, opts) {
    const room = entry.room;
    const ev = LK.RoomEvent || {};
    const notify = (participant) => {
      const id = String(participant?.identity || "").trim();
      if (!id) return;
      const rec = _buildParticipantStream(entry.remotes, id);
      _syncRemoteParticipant(rec, participant);
      opts.onRemoteMedia?.(id, { ...rec, participantCount: 1 + (room.remoteParticipants?.size || 0) });
    };
    for (const name of [ev.TrackSubscribed || "trackSubscribed", ev.TrackUnsubscribed || "trackUnsubscribed"]) {
      room.on?.(name, (_t, _p, participant) => notify(participant));
    }
    for (const name of [ev.TrackMuted || "trackMuted", ev.TrackUnmuted || "trackUnmuted"]) {
      room.on?.(name, (_p, participant) => notify(participant));
    }
    room.on?.(ev.ParticipantConnected || "participantConnected", (p) => notify(p));
    room.on?.(ev.ParticipantDisconnected || "participantDisconnected", (p) => {
      const id = String(p?.identity || "").trim();
      if (id) entry.remotes.delete(id);
      opts.onParticipantsChanged?.(1 + (room.remoteParticipants?.size || 0));
    });
    room.on?.(ev.Connected || "connected", () => { entry.connected = true; });
    room.on?.(ev.Disconnected || "disconnected", () => { entry.connected = false; });
    return notify;
  }

  async function joinGroupRoom(groupId, lkCfg, opts = {}) {
    if (!groupId || !lkCfg?.configured || !lkCfg?.url || !lkCfg?.token) return null;
    const LK = await _ensureLk();
    if (!LK?.Room) return null;
    const prev = _rooms.get(groupId);
    if (prev && prev.roomName === lkCfg.roomName && prev.connected) {
      if (opts.localStream) prev.localStream = opts.localStream;
      await setGroupMuted(groupId, Boolean(opts.muted));
      const wantCam = !opts.camOff;
      const vTrack = wantCam ? (prev.localStream?.getVideoTracks?.() || []).find((t) => t.readyState !== "ended") || null : null;
      await setGroupCamera(groupId, wantCam, vTrack);
      return prev;
    }
    if (prev) await leaveGroupRoom(groupId);

    const room = new LK.Room({ adaptiveStream: true, dynacast: true });
    const entry = {
      groupId, roomName: lkCfg.roomName, url: lkCfg.url, room, connected: false,
      localStream: opts.localStream || null, muted: Boolean(opts.muted), camOff: Boolean(opts.camOff),
      audioPub: null, videoPub: null, remotes: new Map(),
    };
    _rooms.set(groupId, entry);
    const notify = _bindRoomListeners(entry, LK, opts);
    try {
      await room.connect(lkCfg.url, lkCfg.token);
      entry.connected = true;
      opts.onConnected?.({ roomName: lkCfg.roomName, participantCount: 1 + (room.remoteParticipants?.size || 0) });
      await _publishLocalTracks(entry, LK);
      for (const p of room.remoteParticipants?.values?.() || []) notify(p);
      return entry;
    } catch (err) {
      _warn("connect", err);
      _rooms.delete(groupId);
      try { await room.disconnect?.(); } catch (_) { /* cleanup */ }
      return null;
    }
  }

  async function setGroupMuted(groupId, muted) {
    const entry = _rooms.get(groupId);
    if (!entry) return false;
    entry.muted = Boolean(muted);
    for (const tr of entry.localStream?.getAudioTracks?.() || []) tr.enabled = !entry.muted;
    try {
      if (entry.audioPub) {
        if (entry.muted) await entry.audioPub.mute?.();
        else await entry.audioPub.unmute?.();
      } else {
        await entry.room?.localParticipant?.setMicrophoneEnabled?.(!entry.muted);
      }
    } catch (err) {
      _warn("setMuted", err);
    }
    return true;
  }

  async function setGroupCamera(groupId, enabled, videoTrack) {
    const entry = _rooms.get(groupId);
    if (!entry) return false;
    const LK = _lk();
    entry.camOff = !enabled;
    for (const tr of entry.localStream?.getVideoTracks?.() || []) tr.enabled = Boolean(enabled);
    try {
      if (enabled && videoTrack && !entry.videoPub && entry.room?.localParticipant) {
        entry.videoPub = await entry.room.localParticipant.publishTrack(videoTrack, {
          source: LK?.Track?.Source?.Camera || "camera",
        });
      } else if (entry.videoPub) {
        if (enabled) await entry.videoPub.unmute?.();
        else await entry.videoPub.mute?.();
      }
    } catch (err) {
      _warn("setCamera", err);
    }
    return true;
  }

  async function leaveGroupRoom(groupId) {
    const entry = _rooms.get(groupId);
    if (!entry) return;
    _rooms.delete(groupId);
    entry.connected = false;
    try { await entry.room?.disconnect?.(); } catch (err) { _warn("disconnect", err); }
  }

  function getRoomInfo(groupId) {
    const entry = _rooms.get(groupId);
    if (!entry) return null;
    const roomState = String(entry.room?.state || "");
    return {
      connected: Boolean(entry.connected || roomState === "connected"),
      state: roomState,
      roomName: entry.roomName,
      participantCount: 1 + (entry.room?.remoteParticipants?.size || 0),
    };
  }

  const api = { joinGroupRoom, setGroupMuted, setGroupCamera, leaveGroupRoom, getRoomInfo };
  root.CadCallLiveKit = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

