/** Lego Layout, Direct Floating Geometry (+30%), & Isolated Group State Store for Admin CAD. */
(function (root) {
  const _tok = (p) => `${p}_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 8)}`;
  const _view = () => root.CadCallStageView || null;
  const _drag = () => root.CadCallLegoDrag || null;

  function defaultFloatingPos(offsetIndex) {
    const w = _view()?.POPOUT_TILE_W || 324;
    const h = _view()?.POPOUT_TILE_H || 296;
    const vw = Number(root.innerWidth) || 1280;
    const vh = Number(root.innerHeight) || 800;
    const gap = 16;
    const cols = Math.max(1, Math.floor((vw - 32 + gap) / (w + gap)));
    const col = offsetIndex % cols;
    const row = Math.floor(offsetIndex / cols) % 2;
    const rawX = vw - w - 24 - col * (w + gap);
    const rawY = vh - h - 24 - row * (h + gap);
    return _drag()?.clampPosition
      ? _drag().clampPosition(rawX, rawY, w, h)
      : { x: Math.max(16, rawX), y: Math.max(16, rawY) };
  }

  function pruneCallFromGroups(sessions, groups, callId) {
    const dissolved = [];
    for (const [gid, g] of Array.from(groups.entries())) {
      const idx = g.callIds.indexOf(callId);
      if (idx === -1) continue;
      g.callIds.splice(idx, 1);
      if (g.callIds.length <= 1) {
        const lastId = g.callIds[0];
        const last = lastId ? sessions.get(lastId) : null;
        if (last) {
          last.placement = "floating";
          last.groupId = null;
          last.x = g.x;
          last.y = g.y;
        }
        groups.delete(gid);
        dissolved.push({ group: g, remainingSession: last });
      }
    }
    return dissolved;
  }

  function popOutCall(sessions, groups, callId, { clientX, clientY, originRect } = {}) {
    const s = sessions.get(callId);
    if (!s) return null;
    pruneCallFromGroups(sessions, groups, callId);
    const w = _view()?.POPOUT_TILE_W || 324;
    const h = _view()?.POPOUT_TILE_H || 296;
    const fb = defaultFloatingPos(sessions.size);
    const cx = Number.isFinite(clientX) ? clientX - w / 2 : (originRect ? originRect.left : fb.x);
    const cy = Number.isFinite(clientY) ? clientY - Math.min(48, h / 3) : (originRect ? originRect.top : fb.y);
    const clamped = _drag()?.clampPosition
      ? _drag().clampPosition(cx, cy, w, h)
      : { x: Math.max(12, Math.round(cx)), y: Math.max(12, Math.round(cy)) };
    s.placement = "floating";
    s.groupId = null;
    s.x = clamped.x;
    s.y = clamped.y;
    s.justPoppedOut = true;
    return s;
  }

  function moveFloatingEntity(sessions, groups, entityKey, x, y) {
    const [kind, id] = String(entityKey || "").split(":");
    if (kind === "call" && sessions.has(id)) {
      const s = sessions.get(id);
      s.x = Math.round(x);
      s.y = Math.round(y);
    } else if (kind === "group" && groups.has(id)) {
      const g = groups.get(id);
      g.x = Math.round(x);
      g.y = Math.round(y);
    }
  }

  function _collectEntity(sessions, groups, entityKey) {
    const [kind, id] = String(entityKey || "").split(":");
    if (kind === "call" && sessions.has(id)) {
      const s = sessions.get(id);
      return { kind, id, callIds: [id], x: s.x, y: s.y };
    }
    if (kind === "group" && groups.has(id)) {
      const g = groups.get(id);
      return { kind, id, callIds: [...g.callIds], x: g.x, y: g.y, group: g };
    }
    return null;
  }

  function resolveLegoMergeMediaMode(srcMembers, tgtMembers) {
    const srcList = Array.isArray(srcMembers) ? srcMembers : [];
    const tgtList = Array.isArray(tgtMembers) ? tgtMembers : [];
    const all = [...tgtList, ...srcList];
    const isVid = (m) => String(m?.mode || "").toLowerCase() === "video";
    const totalVideo = all.filter(isVid).length;
    const totalVoice = all.length - totalVideo;
    if (totalVideo === 0) {
      return { mode: "voice", reason: "unanimous_voice", majorBlockSessionIds: [], videoCount: 0, voiceCount: totalVoice };
    }
    if (totalVoice === 0) {
      return { mode: "video", reason: "unanimous_video", majorBlockSessionIds: [], videoCount: totalVideo, voiceCount: 0 };
    }
    let major = null;
    if (tgtList.length > srcList.length && tgtList.length >= 2) major = tgtList;
    else if (srcList.length > tgtList.length && srcList.length >= 2) major = srcList;

    if (major) {
      const majorVideo = major.filter(isVid).length;
      const majorVoice = major.length - majorVideo;
      const majorIds = major.map((m) => m.callId).filter(Boolean);
      if (majorVideo > majorVoice) {
        return {
          mode: "video", reason: "major_video_majority", majorBlockSessionIds: majorIds,
          videoCount: totalVideo, voiceCount: totalVoice, majorVideoCount: majorVideo, majorVoiceCount: majorVoice,
        };
      }
      return {
        mode: "voice", reason: "major_voice_majority", majorBlockSessionIds: majorIds,
        videoCount: totalVideo, voiceCount: totalVoice, majorVideoCount: majorVideo, majorVoiceCount: majorVoice,
      };
    }
    return {
      mode: "voice", reason: "conflict_default_voice", majorBlockSessionIds: [],
      videoCount: totalVideo, voiceCount: totalVoice,
    };
  }

  function _buildMergedGroup(groupId, mergedIds, members, priorGroup, tgt, resolution) {
    const cellW = _view()?.LEGO_CELL_W || 248;
    const cellH = _view()?.LEGO_CELL_H || 220;
    const rows = Math.ceil((mergedIds.length + (mergedIds.length % 2)) / 2);
    const clamped = _drag()?.clampPosition
      ? _drag().clampPosition(tgt.x, tgt.y, cellW * 2 + 24, rows * cellH + 88)
      : { x: Math.max(12, Math.round(tgt.x)), y: Math.max(12, Math.round(tgt.y)) };
    const resolvedMode = resolution.mode;
    const anyCamOn = members.some((m) => m.mode === "video" && !m.camOff);
    const downgradedIds = resolvedMode === "voice" ? members.filter((m) => m.mode === "video").map((m) => m.callId) : [];
    const upgradedIds = resolvedMode === "video" ? members.filter((m) => m.mode !== "video").map((m) => m.callId) : [];
    const preMergeModes = Object.fromEntries(members.map((m) => [m.callId, m.mode === "video" ? "video" : "voice"]));
    const groupCamOff = resolvedMode !== "video"
      ? true
      : (priorGroup && priorGroup.mode === "video" ? Boolean(priorGroup.camOff) : !anyCamOn);
    return {
      id: groupId,
      callIds: mergedIds,
      x: clamped.x,
      y: clamped.y,
      mode: resolvedMode,
      muted: priorGroup ? Boolean(priorGroup.muted) : members.every((m) => m.muted),
      speakerOff: priorGroup ? Boolean(priorGroup.speakerOff) : members.every((m) => m.speakerOff),
      camOff: groupCamOff,
      mergedSessionId: priorGroup?.mergedSessionId || (groupId.startsWith("lego_") ? groupId : `lego_${groupId}`).replace(/[^a-zA-Z0-9_-]+/g, "_"),
      transportMode: priorGroup?.transportMode || "p2p",
      livekitRoomName: priorGroup?.livekitRoomName || null,
      localStream: priorGroup?.localStream || null,
      lastResolution: { ...resolution, downgradedIds, upgradedIds, preMergeModes },
    };
  }

  function _syncRingingStatusText(s) {
    if (s && s.phase === "ringingOut") {
      s.statusText = s.mode === "video" ? "Memanggil Video..." : "Memanggil Suara...";
    }
  }

  function groupCalls(sessions, groups, sourceEntityKey, targetEntityKey) {
    if (!sourceEntityKey || !targetEntityKey || sourceEntityKey === targetEntityKey) return null;
    const src = _collectEntity(sessions, groups, sourceEntityKey);
    const tgt = _collectEntity(sessions, groups, targetEntityKey);
    if (!src || !tgt) return null;
    const srcMembers = src.callIds.map((cid) => sessions.get(cid)).filter(Boolean);
    const tgtMembers = tgt.callIds.map((cid) => sessions.get(cid)).filter(Boolean);
    const mergedIds = Array.from(new Set([...tgt.callIds, ...src.callIds])).filter((id) => sessions.has(id));
    if (mergedIds.length < 2) return null;
    const resolution = resolveLegoMergeMediaMode(srcMembers, tgtMembers);
    const priorGroup = tgt.group || src.group || null;
    if (src.kind === "group") groups.delete(src.id);
    const groupId = tgt.kind === "group" ? tgt.id : _tok("lego");
    const members = mergedIds.map((cid) => sessions.get(cid)).filter(Boolean);
    const group = _buildMergedGroup(groupId, mergedIds, members, priorGroup, tgt, resolution);
    groups.set(groupId, group);
    for (const cid of mergedIds) {
      const s = sessions.get(cid);
      if (s) {
        s.placement = "grouped";
        s.groupId = groupId;
        s.mode = group.mode;
        _syncRingingStatusText(s);
        if (group.mode === "voice") {
          s.camOff = true;
          s.remoteCamOff = true;
          s.hasRemoteVideo = false;
        } else {
          s.camOff = group.camOff;
        }
      }
    }
    return group;
  }

  function unplugCallFromGroup(sessions, groups, callId, opts = {}) {
    const s = sessions.get(callId);
    if (!s || s.placement !== "grouped") return null;
    const g = groups.get(s.groupId);
    const w = _view()?.POPOUT_TILE_W || 324;
    const h = _view()?.POPOUT_TILE_H || 296;
    const vw = Number(root.innerWidth) || 1280;
    const gx = g?.x ?? 40;
    const gy = g?.y ?? 40;
    const defaultX = gx - w - 18 >= 12 ? gx - w - 18 : Math.min(vw - w - 12, gx + w + 18);
    const baseX = Number.isFinite(opts.clientX) && opts.viaHold ? defaultX : (Number.isFinite(opts.clientX) ? opts.clientX - w / 2 : defaultX);
    const baseY = Number.isFinite(opts.clientY) && opts.viaHold ? gy : (Number.isFinite(opts.clientY) ? opts.clientY - h / 3 : gy + 24);
    const prevGroup = g ? { ...g, callIds: [...g.callIds] } : null;
    const dissolved = pruneCallFromGroups(sessions, groups, callId);
    const pos = _drag()?.clampPosition ? _drag().clampPosition(baseX, baseY, w, h) : { x: baseX, y: baseY };
    s.placement = "floating";
    s.groupId = null;
    s.x = pos.x;
    s.y = pos.y;
    s.justPoppedOut = true;
    return { session: s, previousGroup: prevGroup, dissolved };
  }

  const api = { defaultFloatingPos, pruneCallFromGroups, popOutCall, moveFloatingEntity, resolveLegoMergeMediaMode, groupCalls, unplugCallFromGroup };
  root.CadCallLegoStore = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);
