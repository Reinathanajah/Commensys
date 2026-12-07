/** Admin CAD Top-Layer Multi-Session Call UI Orchestrator, Isolated Audio/Video Sinks, & Ringtones. */
(function (root) {
  let _ringTimer = null;
  let _audioCtx = null;
  let _durTimer = null;
  let _elapsedS = 0;
  let _lastLayoutSig = "";

  const _view = () => root.CadCallStageView || null;
  const _drag = () => root.CadCallLegoDrag || null;

  function _ctxAudio() {
    if (_audioCtx) return _audioCtx;
    const Ctor = root.AudioContext || root.webkitAudioContext;
    if (typeof Ctor !== "function") return null;
    try { return (_audioCtx = new Ctor()); }
    catch (err) { console.debug?.("[CADCallUI] AudioContext init skipped:", err?.message || err); return null; }
  }

  function _tone(freq, delayMs, durS, gainPeak) {
    const ctx = _ctxAudio();
    if (!ctx) return;
    setTimeout(() => {
      try {
        if (ctx.state === "suspended") ctx.resume?.();
        const osc = ctx.createOscillator();
        const g = ctx.createGain();
        const now = ctx.currentTime;
        osc.type = "sine";
        osc.frequency.setValueAtTime(freq, now);
        g.gain.setValueAtTime(0.0001, now);
        g.gain.exponentialRampToValueAtTime(gainPeak, now + 0.03);
        g.gain.exponentialRampToValueAtTime(0.0001, now + durS);
        osc.connect(g);
        g.connect(ctx.destination);
        osc.start(now);
        osc.stop(now + durS + 0.02);
      } catch (err) { console.debug?.("[CADCallUI] Ringtone skipped:", err?.message || err); }
    }, delayMs);
  }

  function stopTones() { if (_ringTimer) { clearInterval(_ringTimer); _ringTimer = null; } }

  function startOutgoingTone() {
    if (_ringTimer) return;
    const pulse = () => { _tone(440, 0, 0.42, 0.045); _tone(480, 0, 0.42, 0.035); };
    pulse();
    _ringTimer = setInterval(pulse, 2400);
    _ringTimer?.unref?.();
  }

  function _fmtSec(sec) {
    const s = Math.max(0, Math.floor(Number(sec) || 0));
    return `${String(Math.floor(s / 60)).padStart(2, "0")}:${String(s % 60).padStart(2, "0")}`;
  }

  function stopDurationTimer() { if (_durTimer) { clearInterval(_durTimer); _durTimer = null; } _elapsedS = 0; }

  function startDurationTimer(onTick) {
    stopDurationTimer();
    _durTimer = setInterval(() => {
      _elapsedS += 1;
      const fmt = _fmtSec(_elapsedS);
      const el = root.document?.getElementById?.("cad-call-status-label");
      if (el) el.textContent = fmt;
      onTick?.(fmt);
    }, 1000);
    _durTimer?.unref?.();
  }

  function syncDurationTicker(sessions) {
    const active = (Array.isArray(sessions) ? sessions : []).filter((s) => s.phase === "active");
    if (!active.length) {
      if (_durTimer) { clearInterval(_durTimer); _durTimer = null; }
      return;
    }
    if (_durTimer) return;
    _durTimer = setInterval(() => {
      const list = root.CadVoiceCall?.getSessions?.() || [];
      let anyActive = false;
      for (const s of list) {
        if (s.phase !== "active") continue;
        anyActive = true;
        s.elapsedS = (Number(s.elapsedS) || 0) + 1;
        const fmt = _fmtSec(s.elapsedS);
        s.statusText = fmt;
        for (const el of root.document?.querySelectorAll?.(`[data-call-timer="${s.callId}"]`) || []) {
          el.textContent = fmt;
        }
      }
      if (!anyActive && _durTimer) { clearInterval(_durTimer); _durTimer = null; }
    }, 1000);
    _durTimer?.unref?.();
  }

  function _ensureOverlayHost() {
    const d = root.document;
    if (typeof d?.createElement !== "function") return null;
    let el = d.getElementById("cad-voice-call-overlay");
    if (!el && d.body?.appendChild) {
      el = d.createElement("div");
      el.id = "cad-voice-call-overlay";
      el.className = "cad-call-overlay-layer";
      d.body.appendChild(el);
    }
    return el;
  }

  function _bindEl(el, stream, muted) {
    if (!el) return;
    if (typeof muted === "boolean") el.muted = muted;
    if (!stream) return;
    if (el.srcObject !== stream) el.srcObject = stream;
    el.play?.().catch?.((err) => console.debug?.("[CADCallUI] Media play blocked:", err?.message || err));
  }

  function _attachSessionStreams(s, groupMap) {
    const d = root.document;
    if (!d || !s) return;
    const g = s.groupId ? groupMap.get(s.groupId) : null;
    const effectiveSpeakerOff = g ? Boolean(g.speakerOff) : Boolean(s.speakerOff);
    const activeRemote = (g?.transportMode === "livekit" && s.livekitRemoteStream) ? s.livekitRemoteStream : s.remoteStream;
    const aud = d.querySelector?.(`[data-remote-audio-for="${s.callId}"]`) || d.getElementById?.("cad-remote-call-audio");
    _bindEl(aud, activeRemote, effectiveSpeakerOff);
    if (s.mode === "video" && !s.remoteCamOff) {
      const rv = d.querySelector?.(`[data-remote-video-for="${s.callId}"]`) || d.getElementById?.("cad-remote-call-video");
      _bindEl(rv, activeRemote, true);
    }
    if (s.placement !== "grouped" && s.mode === "video" && !s.camOff) {
      const lv = d.querySelector?.(`[data-local-video-for="${s.callId}"]`) || d.getElementById?.("cad-local-call-video");
      _bindEl(lv, s.localStream, true);
    }
  }

  function _attachGroupStreams(g, members) {
    const d = root.document;
    if (!d || !g || g.camOff) return;
    const lv = d.querySelector?.(`[data-local-video-for="group:${g.id}"]`);
    const stream = g.localStream || members.find((m) => m.localStream?.getVideoTracks?.().length)?.localStream || null;
    _bindEl(lv, stream, true);
  }

  function _bindActionButtons(scope, handlers) {
    if (!scope || typeof scope.querySelectorAll !== "function") return;
    const wire = (sel, fn) => {
      for (const btn of scope.querySelectorAll(sel)) {
        btn.onclick = (e) => {
          e?.stopPropagation?.();
          fn?.(btn.getAttribute("data-call-id"), btn.getAttribute("data-group-id"), btn);
        };
      }
    };
    wire(".btn-cad-call-mute", (cid, gid) => (gid ? handlers.onGroupMute?.(gid) : handlers.onToggleMute?.(cid)));
    wire(".btn-cad-call-cam", (cid, gid) => (gid ? handlers.onGroupCamera?.(gid) : handlers.onToggleCamera?.(cid)));
    wire(".btn-cad-call-speaker", (cid, gid) => (gid ? handlers.onGroupSpeaker?.(gid) : handlers.onToggleSpeaker?.(cid)));
    wire(".btn-cad-call-hangup", (cid, gid) => (gid ? handlers.onGroupHangup?.(gid) : handlers.onHangup?.(cid)));
    wire(".btn-cad-perm-grant", (cid) => handlers.onPermGrant?.(cid));
    wire(".btn-cad-perm-cancel", (cid) => handlers.onPermCancel?.(cid));
  }

  function _computeLayoutSig(sessions, groups) {
    const gSig = groups.map((g) => `${g.id}:${g.mode}:${g.transportMode || "p2p"}:${(g.callIds || []).join(",")}`).join("|");
    const sSig = sessions
      .map((s) => `${s.callId}:${s.placement}:${s.groupId || ""}:${s.mode}:${s.phase}:${s.hasRemoteVideo ? 1 : 0}:${s.remoteCamOff ? 1 : 0}:${s.permPrompt || ""}:${s.syntheticAudio ? 1 : 0}`)
      .join("|");
    return `${gSig}||${sSig}`;
  }

  function _patchButtonVisual(btn, vis) {
    if (!btn || !vis) return;
    btn.classList?.toggle?.("is-active", vis.active);
    btn.title = vis.title;
    btn.setAttribute?.("aria-label", vis.title);
    btn.innerHTML = vis.svg;
  }

  function _patchPipVisibility(el, visible) {
    if (!el?.style) return;
    el.style.opacity = visible ? "1" : "0";
    el.style.pointerEvents = visible ? "auto" : "none";
  }

  function _patchWorkspaceInPlace(host, sessions, groups, byId, view) {
    if (typeof host.querySelector !== "function" || typeof view.getControlVisual !== "function") return false;
    for (const g of groups) {
      const gEl = host.querySelector(`[data-group-id="${g.id}"]`);
      if (!gEl) return false;
      const members = (g.callIds || []).map((id) => byId.get(id)).filter(Boolean);
      const camOn = g.mode === "video" && !g.camOff;
      _patchButtonVisual(gEl.querySelector(`.btn-cad-call-mute[data-group-id="${g.id}"]`), view.getControlVisual("mute", g.muted));
      _patchButtonVisual(gEl.querySelector(`.btn-cad-call-cam[data-group-id="${g.id}"]`), view.getControlVisual("cam", camOn));
      _patchButtonVisual(gEl.querySelector(`.btn-cad-call-speaker[data-group-id="${g.id}"]`), view.getControlVisual("speaker", !g.speakerOff));
      const hasVid = Boolean(camOn && (g.localStream?.getVideoTracks?.().length || members.some((m) => m.hasLocalVideo)));
      _patchPipVisibility(gEl.querySelector(`[data-local-video-for="group:${g.id}"]`), hasVid);
    }
    for (const s of sessions) {
      for (const lbl of host.querySelectorAll?.(`[data-call-timer="${s.callId}"]`) || []) lbl.textContent = s.statusText;
      if (s.placement === "grouped") continue;
      const cEl = host.querySelector(`[data-call-id="${s.callId}"][data-placement="floating"]`);
      if (!cEl) return false;
      const camOn = s.mode === "video" && !s.camOff;
      _patchButtonVisual(cEl.querySelector(`.btn-cad-call-mute[data-call-id="${s.callId}"]`), view.getControlVisual("mute", s.muted));
      _patchButtonVisual(cEl.querySelector(`.btn-cad-call-cam[data-call-id="${s.callId}"]`), view.getControlVisual("cam", camOn));
      _patchButtonVisual(cEl.querySelector(`.btn-cad-call-speaker[data-call-id="${s.callId}"]`), view.getControlVisual("speaker", !s.speakerOff));
      _patchPipVisibility(cEl.querySelector(`[data-local-video-for="${s.callId}"]`), Boolean(s.hasLocalVideo && camOn));
    }
    return true;
  }

  function _mountWorkspaceHtml(host, groups, floatingStandalone, byId, view, handlers) {
    const groupHtml = groups
      .map((g) => {
        const members = (g.callIds || []).map((id) => byId.get(id)).filter(Boolean);
        return members.length >= 2 ? view.renderLegoGroupBox(g, members) : "";
      })
      .join("");
    const floatHtml = floatingStandalone.map((s) => view.renderFloatingCallBox(s)).join("");
    host.innerHTML = `${groupHtml}${floatHtml}`;
    _bindActionButtons(host, handlers);
    for (const entity of host.querySelectorAll?.("[data-lego-entity]") || []) {
      _drag()?.bindFloatingDrag?.(entity, entity.getAttribute("data-lego-entity"), handlers);
    }
  }

  function renderWorkspace(sessionsList, groupsList, handlers = {}) {
    const host = _ensureOverlayHost();
    const sessions = Array.isArray(sessionsList) ? sessionsList : [];
    const groups = Array.isArray(groupsList) ? groupsList : [];
    const view = _view();
    if (!sessions.length) {
      stopTones();
      stopDurationTimer();
      _lastLayoutSig = "";
      if (host) host.innerHTML = "";
      return;
    }
    if (!sessions.some((s) => s.phase === "ringingOut") || sessions.some((s) => s.phase === "active")) stopTones();
    syncDurationTicker(sessions);

    const byId = new Map(sessions.map((s) => [s.callId, s]));
    const groupMap = new Map(groups.map((g) => [g.id, g]));
    const floatingStandalone = sessions.filter((s) => s.placement !== "grouped");
    const nextSig = _computeLayoutSig(sessions, groups);

    if (host && view) {
      const canPatch = Boolean(_lastLayoutSig && _lastLayoutSig === nextSig && host.innerHTML);
      const patched = canPatch && _patchWorkspaceInPlace(host, sessions, groups, byId, view);
      if (!patched) {
        _mountWorkspaceHtml(host, groups, floatingStandalone, byId, view, handlers);
        _lastLayoutSig = nextSig;
      }
      for (const s of floatingStandalone) s.justPoppedOut = false;
    }

    for (const s of sessions) _attachSessionStreams(s, groupMap);
    for (const g of groups) {
      const members = (g.callIds || []).map((id) => byId.get(id)).filter(Boolean);
      _attachGroupStreams(g, members);
    }
  }

  function _renderLegacyFallbackCard(s) {
    const _esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));
    const isVideo = s.mode === "video";
    const showRemoteVid = s.phase === "active" && s.hasRemoteVideo && !s.remoteCamOff;
    const showLocalPip = s.hasLocalVideo && !s.camOff;
    const localPipStyle = showLocalPip ? "opacity:1;pointer-events:auto;" : "opacity:0;pointer-events:none;";
    const cardCls = isVideo ? "cad-call-floating-card is-video-call" : "cad-call-floating-card";
    const stageHtml = isVideo
      ? `<div class="cad-call-video-stage${showRemoteVid ? " is-remote-active" : ""}"><video id="cad-remote-call-video" autoplay playsinline muted class="cad-call-remote-video" style="opacity:${showRemoteVid ? 1 : 0};"></video><video id="cad-local-call-video" autoplay playsinline muted class="cad-call-local-pip is-standalone-spacious" style="${localPipStyle}"></video></div>`
      : "";
    const synthHtml = s.syntheticAudio
      ? `<div id="cad-call-synthetic-badge" class="cad-call-synth-note">Mikrofon nonaktif / stream hening</div>`
      : "";
    return `<div class="${cardCls}" role="dialog" aria-label="Panggilan In-App Commenmin">${stageHtml}<div class="p-3.5"><div class="text-sm font-bold text-white">${_esc(s.targetName)}</div><div id="cad-call-status-label" class="text-xs text-gray-200">${_esc(s.statusText)}</div>${synthHtml}</div><audio id="cad-remote-call-audio" autoplay playsinline class="hidden"></audio></div>`;
  }

  function renderCallCard(s, handlers = {}) {
    const host = _ensureOverlayHost();
    if (!host) return;
    _lastLayoutSig = "";
    if (!s) { stopTones(); stopDurationTimer(); host.innerHTML = ""; return; }
    const view = _view();
    host.innerHTML = view ? view.renderFloatingCallBox(s, { legacy: true }) : _renderLegacyFallbackCard(s);
    _attachSessionStreams(s, new Map());
    _bindActionButtons(host, handlers);
  }

  function syncAccountCallButtons(activeUserIds) {
    const doc = root.document;
    if (!doc?.querySelectorAll) return;
    const activeSet = new Set((activeUserIds || []).map((u) => String(u || "").trim()).filter(Boolean));
    for (const btn of doc.querySelectorAll("[data-call-mode][data-user-id]")) {
      const uid = String(btn.getAttribute("data-user-id") || "").trim();
      const baseDisabled = btn.getAttribute("data-call-base-disabled") === "true";
      const inCall = Boolean(uid && activeSet.has(uid));
      const shouldDisable = baseDisabled || inCall;
      btn.disabled = shouldDisable;
      if (shouldDisable) btn.setAttribute("aria-disabled", "true");
      else btn.removeAttribute("aria-disabled");
      btn.classList?.toggle?.("is-call-active-dimmed", inCall);
      if (inCall) {
        btn.title = "Sedang dalam panggilan (akhiri panggilan untuk menelepon lagi)";
      } else {
        const defTitle = btn.getAttribute("data-call-default-title");
        if (defTitle) btn.title = defTitle;
      }
    }
  }

  const uiApi = { startOutgoingTone, stopTones, startDurationTimer, stopDurationTimer, syncDurationTicker, syncAccountCallButtons, renderWorkspace, renderCallCard };
  root.CadCallUi = uiApi;
  if (typeof module !== "undefined" && module.exports) module.exports = uiApi;
})(typeof globalThis !== "undefined" ? globalThis : window);
