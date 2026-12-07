/** Clean Frameless Floating Call & Lego Composite Group View Renderer for Admin CAD. */
(function (root) {
  const _esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));

  const DOCK_BASE_W = 248;
  const DOCK_BASE_H = 228;
  const POPOUT_SCALE = 1.3;
  const POPOUT_TILE_W = Math.round(DOCK_BASE_W * POPOUT_SCALE);
  const POPOUT_TILE_H = Math.round(DOCK_BASE_H * POPOUT_SCALE);
  const LEGO_CELL_W = 248;
  const LEGO_CELL_H = 220;

  const _SVG_PATHS = {
    mic: '<path d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3Z"/><path d="M19 10v2a7 7 0 0 1-14 0v-2"/><line x1="12" x2="12" y1="19" y2="22"/>',
    micOff: '<line x1="2" x2="22" y1="2" y2="22"/><path d="M18.89 13.23A7.12 7.12 0 0 0 19 12v-2"/><path d="M5 10v2a7 7 0 0 0 12 5"/><path d="M15 9.34V5a3 3 0 0 0-5.68-1.33"/><path d="M9 9v3a3 3 0 0 0 5.12 2.12"/><line x1="12" x2="12" y1="19" y2="22"/>',
    video: '<path d="m16 13 5.223 3.482a.5.5 0 0 0 .777-.416V7.87a.5.5 0 0 0-.752-.432L16 10.5"/><rect x="2" y="6" width="14" height="12" rx="2"/>',
    videoOff: '<path d="M10.66 6H14a2 2 0 0 1 2 2v2.5l5.248-3.062A.5.5 0 0 1 22 7.87v8.196"/><path d="M16 16a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h2"/><path d="m2 2 20 20"/>',
    speaker: '<polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><path d="M15.54 8.46a5 5 0 0 1 0 7.07"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/>',
    speakerOff: '<polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><line x1="22" x2="16" y1="9" y2="15"/><line x1="16" x2="22" y1="9" y2="15"/>',
    hangup: '<path d="M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72 12.84 12.84 0 0 0 .7 2.81 2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45 12.84 12.84 0 0 0 2.81.7A2 2 0 0 1 22 16.92Z"/>',
  };

  function _svg(name, size = 16) {
    return `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${_SVG_PATHS[name] || ""}</svg>`;
  }

  function _safeAvatar(raw) {
    const s = String(raw || "").trim();
    return (/^data:image\/(png|jpeg|jpg|webp);base64,[A-Za-z0-9+/=]+$/i.test(s) || /^https?:\/\/\S+$/i.test(s)) ? s : "";
  }

  function _initials(name) {
    const clean = String(name || "US").trim();
    const parts = clean.split(/\s+/).filter(Boolean);
    return parts.length >= 2 ? `${parts[0][0]}${parts[1][0]}`.toUpperCase() : clean.slice(0, 2).toUpperCase() || "US";
  }

  function _renderAvatar(s, sizePx) {
    const src = _safeAvatar(s.targetAvatarData);
    const bg = /^#[0-9a-f]{6}$/i.test(String(s.targetAvatarColor || "")) ? s.targetAvatarColor : "#1d4ed8";
    const style = `width:${sizePx}px;height:${sizePx}px;background-color:${bg};`;
    if (src) {
      return `<div class="cad-call-peer-avatar" style="${style}"><img src="${_esc(src)}" alt="${_esc(s.targetName)}" /></div>`;
    }
    return `<div class="cad-call-peer-avatar" style="${style}"><span>${_esc(_initials(s.targetName))}</span></div>`;
  }

  function _renderPermPrompt(s) {
    if (!s.permPrompt) return "";
    const label = s.permPrompt === "camera" ? "Camera" : "Microphone";
    return `
      <div class="cad-call-perm-banner" data-call-id="${_esc(s.callId)}">
        <span>Izinkan <strong>${label}</strong></span>
        <div class="cad-call-perm-actions">
          <button type="button" class="btn-cad-perm-cancel" data-call-id="${_esc(s.callId)}">Batal</button>
          <button type="button" class="btn-cad-perm-grant" data-call-id="${_esc(s.callId)}">Izinkan</button>
        </div>
      </div>`;
  }

  function _stageAttrs(variant) {
    const isLegacy = variant === "legacy";
    return {
      avatarSize: variant === "lego" ? 50 : 66,
      isLego: variant === "lego",
      statusId: isLegacy ? ' id="cad-call-status-label"' : "",
      localId: isLegacy ? ' id="cad-local-call-video"' : "",
      remoteId: isLegacy ? ' id="cad-remote-call-video"' : "",
      audioId: isLegacy ? ' id="cad-remote-call-audio"' : "",
    };
  }

  function _renderVideoStageHtml(s, attrs, synthHtml) {
    const showRemoteVid = s.phase === "active" && s.hasRemoteVideo && !s.remoteCamOff;
    const showLocalPip = !attrs.isLego && s.hasLocalVideo && !s.camOff;
    const pipStyle = showLocalPip ? "opacity:1;pointer-events:auto;" : "opacity:0;pointer-events:none;";
    const stageCls = showRemoteVid ? "cad-call-video-stage is-remote-active" : "cad-call-video-stage";
    const metaOverlay = showRemoteVid
      ? `<div class="cad-call-remote-overlay-meta"><span class="cad-call-peer-pill">${_esc(s.targetName)}</span><span class="cad-call-timer-pill" data-call-timer="${_esc(s.callId)}">${_esc(s.statusText)}</span></div>`
      : "";
    const localPipHtml = attrs.isLego
      ? ""
      : `<video${attrs.localId} class="cad-call-local-pip is-standalone-spacious" data-local-video-for="${_esc(s.callId)}" autoplay playsinline muted style="${pipStyle}"></video>`;
    return `
      <div class="${stageCls} cad-call-stage-fill">
        <video${attrs.remoteId} class="cad-call-remote-video" data-remote-video-for="${_esc(s.callId)}" autoplay playsinline muted style="opacity:${showRemoteVid ? 1 : 0};"></video>
        <div class="cad-call-video-frosted${showRemoteVid ? " is-hidden" : ""}${showLocalPip ? " has-standalone-pip" : ""}">
          <div class="cad-call-avatar-halo is-static">${_renderAvatar(s, attrs.avatarSize)}</div>
          <div class="cad-call-peer-name">${_esc(s.targetName)}</div>
          <div${attrs.statusId} class="cad-call-status-chip" data-call-timer="${_esc(s.callId)}">${_esc(s.statusText)}</div>
          ${synthHtml}
        </div>
        ${metaOverlay}
        ${localPipHtml}
        <audio${attrs.audioId} data-remote-audio-for="${_esc(s.callId)}" autoplay playsinline class="hidden"></audio>
      </div>`;
  }

  function _renderStageBody(s, variant) {
    const attrs = _stageAttrs(variant);
    const synthHtml = s.syntheticAudio
      ? `<div id="cad-call-synthetic-badge" class="cad-call-synth-note">Mikrofon nonaktif / stream hening</div>`
      : "";
    if (s.mode === "video") return _renderVideoStageHtml(s, attrs, synthHtml);
    return `
      <div class="cad-call-voice-stage cad-call-stage-fill">
        <div class="cad-call-avatar-pulse-wrap">
          <span class="cad-call-pulse-ring ring-1" aria-hidden="true"></span>
          <span class="cad-call-pulse-ring ring-2" aria-hidden="true"></span>
          <div class="cad-call-avatar-halo">${_renderAvatar(s, attrs.avatarSize)}</div>
        </div>
        <div class="cad-call-peer-name">${_esc(s.targetName)}</div>
        <div${attrs.statusId} class="cad-call-status-chip" data-call-timer="${_esc(s.callId)}">${_esc(s.statusText)}</div>
        ${synthHtml}
        <audio${attrs.audioId} data-remote-audio-for="${_esc(s.callId)}" autoplay playsinline class="hidden"></audio>
      </div>`;
  }

  function _renderControlsBar({ scopeAttr, muted, isVideo, camOff, speakerOff, compact = false, grid2x2 = false }) {
    const iconPx = compact ? 15 : 17;
    const cls = grid2x2 ? "cad-call-ctrl-grid2x2" : (compact ? "cad-call-ctrl-row is-compact" : "cad-call-ctrl-row");
    const camActive = isVideo && !camOff;
    const speakerActive = !speakerOff;
    return `
      <div class="${cls}">
        <button type="button" class="cad-call-round-btn btn-cad-call-mute${muted ? " is-active" : ""}" ${scopeAttr} title="${muted ? "Aktifkan Mikrofon" : "Bisukan Mikrofon"}" aria-label="${muted ? "Aktifkan Mikrofon" : "Bisukan Mikrofon"}">${_svg(muted ? "micOff" : "mic", iconPx)}</button>
        <button type="button" class="cad-call-round-btn btn-cad-call-cam${camActive ? " is-active" : ""}" ${scopeAttr} title="${camActive ? "Matikan Kamera" : "Nyalakan Kamera"}" aria-label="${camActive ? "Matikan Kamera" : "Nyalakan Kamera"}">${_svg(camActive ? "video" : "videoOff", iconPx)}</button>
        <button type="button" class="cad-call-round-btn btn-cad-call-speaker${speakerActive ? " is-active" : ""}" ${scopeAttr} title="${speakerActive ? "Matikan Speaker" : "Aktifkan Speaker"}" aria-label="${speakerActive ? "Matikan Speaker" : "Aktifkan Speaker"}">${_svg(speakerActive ? "speaker" : "speakerOff", iconPx)}</button>
        <button type="button" class="cad-call-round-btn is-hangup btn-cad-call-hangup" ${scopeAttr} title="Akhiri Panggilan" aria-label="Akhiri Panggilan">${_svg("hangup", iconPx + 1)}</button>
      </div>`;
  }

  function renderFloatingCallBox(s, { legacy = false } = {}) {
    const isVideo = s.mode === "video";
    const cardCls = `cad-call-floating-card${isVideo ? " is-video-call" : " is-voice-call"}${s.justPoppedOut ? " is-popout-enter" : ""}`;
    const posStyle = legacy
      ? ""
      : `left:${Math.round(s.x)}px;top:${Math.round(s.y)}px;width:${POPOUT_TILE_W}px;height:${POPOUT_TILE_H}px;`;
    return `
      <div class="${cardCls}" data-call-id="${_esc(s.callId)}" data-lego-entity="call:${_esc(s.callId)}" data-placement="floating" data-popout-w="${POPOUT_TILE_W}" data-popout-h="${POPOUT_TILE_H}" style="${posStyle}" role="dialog" aria-label="Panggilan In-App ${_esc(s.targetName)}">
        ${_renderStageBody(s, legacy ? "legacy" : "floating")}
        ${_renderPermPrompt(s)}
        <div class="cad-call-footer-bar">
          ${_renderControlsBar({ scopeAttr: `data-call-id="${_esc(s.callId)}"`, muted: s.muted, isVideo, camOff: s.camOff, speakerOff: s.speakerOff, compact: false })}
        </div>
      </div>`;
  }

  function _renderLegoTile(s, groupId) {
    const isVideo = s.mode === "video";
    return `
      <div class="cad-lego-tile${isVideo ? " is-video-call" : " is-voice-call"}" data-call-id="${_esc(s.callId)}" data-group-id="${_esc(groupId)}" title="Tahan lama untuk memisahkan dari grup" style="width:${LEGO_CELL_W}px;height:${LEGO_CELL_H}px;">
        ${_renderStageBody(s, "lego")}
        ${_renderPermPrompt(s)}
      </div>`;
  }

  function renderLegoGroupBox(group, sessions) {
    const count = sessions.length;
    const isOdd = count % 2 === 1;
    const menuLayout = isOdd ? "odd-lego-slot" : "even-bottom-center";
    const groupMuted = typeof group.muted === "boolean" ? group.muted : sessions.every((s) => s.muted);
    const groupSpeakerOff = typeof group.speakerOff === "boolean" ? group.speakerOff : sessions.every((s) => s.speakerOff);
    const groupCamOn = group.mode === "video" && (typeof group.camOff === "boolean"
      ? !group.camOff
      : sessions.some((s) => s.mode === "video" && !s.camOff));
    const hasAdminLocalVid = Boolean(
      group.mode === "video" && groupCamOn && (group.localStream?.getVideoTracks?.().length || sessions.some((s) => s.hasLocalVideo)),
    );
    const scopeAttr = `data-group-id="${_esc(group.id)}"`;
    const tilesHtml = sessions.map((s) => _renderLegoTile(s, group.id)).join("");
    const adminPipStyle = hasAdminLocalVid ? "opacity:1;pointer-events:auto;" : "opacity:0;pointer-events:none;";
    const adminCompactPip = `<video class="cad-call-local-pip is-lego-compact" data-local-video-for="group:${_esc(group.id)}" autoplay playsinline muted style="${adminPipStyle}"></video>`;

    const oddSlotHtml = isOdd
      ? `
        <div class="cad-lego-controls-slot is-odd-lego-slot" data-menu-layout="odd-lego-slot" style="width:${LEGO_CELL_W}px;height:${LEGO_CELL_H}px;">
          ${_renderControlsBar({ scopeAttr, muted: groupMuted, isVideo: group.mode === "video", camOff: !groupCamOn, speakerOff: groupSpeakerOff, compact: false, grid2x2: true })}
        </div>`
      : "";

    const evenFooterHtml = !isOdd
      ? `
        <div class="cad-lego-controls-bar is-even-bottom-center" data-menu-layout="even-bottom-center">
          ${_renderControlsBar({ scopeAttr, muted: groupMuted, isVideo: group.mode === "video", camOff: !groupCamOn, speakerOff: groupSpeakerOff, compact: false })}
        </div>`
      : "";

    const groupWidth = LEGO_CELL_W * 2 + 8;
    const transportAttr = group.transportMode === "livekit" ? "livekit" : "p2p";
    const modeAttr = group.mode === "video" ? "video" : "voice";
    return `
      <div class="cad-call-lego-group" data-group-id="${_esc(group.id)}" data-lego-entity="group:${_esc(group.id)}" data-call-mode="${modeAttr}" data-tile-count="${count}" data-participant-count="${count + 1}" data-transport-mode="${transportAttr}" data-menu-layout="${menuLayout}" style="left:${Math.round(group.x)}px;top:${Math.round(group.y)}px;width:${groupWidth + 16}px;" role="dialog" aria-label="Grup Panggilan Commenmin (${count + 1} peserta)">
        <div class="cad-lego-grid" style="grid-template-columns:repeat(2,${LEGO_CELL_W}px);">
          ${tilesHtml}
          ${oddSlotHtml}
        </div>
        ${adminCompactPip}
        ${evenFooterHtml}
      </div>`;
  }

  function getControlVisual(kind, active, iconPx = 17) {
    if (kind === "mute") {
      return { active: Boolean(active), title: active ? "Aktifkan Mikrofon" : "Bisukan Mikrofon", svg: _svg(active ? "micOff" : "mic", iconPx) };
    }
    if (kind === "cam") {
      return { active: Boolean(active), title: active ? "Matikan Kamera" : "Nyalakan Kamera", svg: _svg(active ? "video" : "videoOff", iconPx) };
    }
    return { active: Boolean(active), title: active ? "Matikan Speaker" : "Aktifkan Speaker", svg: _svg(active ? "speaker" : "speakerOff", iconPx) };
  }

  const api = {
    DOCK_BASE_W,
    DOCK_BASE_H,
    POPOUT_SCALE,
    POPOUT_TILE_W,
    POPOUT_TILE_H,
    LEGO_CELL_W,
    LEGO_CELL_H,
    getControlVisual,
    renderDockedCallBox: renderFloatingCallBox,
    renderFloatingCallBox,
    renderLegoGroupBox,
  };
  root.CadCallStageView = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);
