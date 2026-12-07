/** Read-only Admin CAD Frameless Photo & Video Lightbox (In-App Flutter Parity, Zero Delete). */
(function (root) {
  let _activeOverlay = null;
  let _activeTeardown = null;

  function formatCadMediaClock(sec) {
    const s = Math.max(0, Math.floor(Number(sec) || 0));
    const mm = String(Math.floor(s / 60)).padStart(2, "0");
    const ss = String(s % 60).padStart(2, "0");
    return `${mm}:${ss}`;
  }

  function parseCadDurationSeconds(raw) {
    if (typeof raw === "number" && Number.isFinite(raw) && raw > 0) return raw;
    const text = String(raw ?? "").trim();
    if (!text) return 0;
    if (text.includes(":")) {
      const parts = text.split(":").map((p) => Number(p.trim()));
      if (parts.length === 2 && parts.every(Number.isFinite)) return Math.max(0, parts[0] * 60 + parts[1]);
      if (parts.length === 3 && parts.every(Number.isFinite)) return Math.max(0, parts[0] * 3600 + parts[1] * 60 + parts[2]);
    }
    const numMatch = text.match(/(\d+(?:\.\d+)?)/);
    return numMatch ? Math.max(0, Number(numMatch[1])) : 0;
  }

  const _esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));
  const _safeUrl = (v) => (typeof root.authorizeMediaUrl === "function" ? root.authorizeMediaUrl(v) : (typeof root.sanitizeUrl === "function" ? root.sanitizeUrl(v) : String(v || "#")));
  const _playSvg = '<svg width="34" height="34" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M8 5.14v14l11-7-11-7Z"/></svg>';
  const _pauseSvg = '<svg width="34" height="34" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><rect x="6" y="5" width="4" height="14" rx="1"/><rect x="14" y="5" width="4" height="14" rx="1"/></svg>';
  const _volOnSvg = '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><path d="M15.54 8.46a5 5 0 0 1 0 7.07"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/></svg>';
  const _volOffSvg = '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><line x1="22" y1="9" x2="16" y2="15"/><line x1="16" y1="9" x2="22" y2="15"/></svg>';
  const _closeSvg = '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M18 6 6 18"/><path d="m6 6 12 12"/></svg>';

  function closeCadMediaLightbox() {
    if (typeof _activeTeardown === "function") {
      try { _activeTeardown(); } catch (_) {}
      _activeTeardown = null;
    }
    if (_activeOverlay && _activeOverlay.parentNode) {
      _activeOverlay.parentNode.removeChild(_activeOverlay);
    }
    _activeOverlay = null;
  }

  function _syncLightboxVideoUi(els, video, totalDur, overrideTime = null) {
    const dur = Number.isFinite(video.duration) && video.duration > 0 ? video.duration : totalDur;
    const cur = overrideTime != null ? overrideTime : (Number.isFinite(video.currentTime) ? video.currentTime : 0);
    const ratio = dur > 0 ? Math.max(0, Math.min(1, cur / dur)) : 0;
    const pct = (ratio * 100).toFixed(3);
    if (els.fill) els.fill.style.width = `${pct}%`;
    if (els.knob) els.knob.style.left = `calc(${pct}% - 3px)`;
    if (els.clock) els.clock.textContent = `${formatCadMediaClock(cur)} / ${formatCadMediaClock(dur)}`;
    if (els.centerBtn) {
      const playing = !video.paused && !video.ended;
      els.centerBtn.innerHTML = playing ? _pauseSvg : _playSvg;
      els.centerBtn.setAttribute("aria-label", playing ? "Jeda video" : "Putar video");
    }
    if (els.muteBtn) {
      els.muteBtn.innerHTML = video.muted ? _volOffSvg : _volOnSvg;
      els.muteBtn.setAttribute("aria-label", video.muted ? "Aktifkan suara video" : "Bisukan suara video");
    }
  }

  function _bindLightboxProgressTrack(track, state, onSeek) {
    if (!track) return;
    track.onpointerdown = (ev) => {
      ev.preventDefault?.();
      state.dragging = true;
      try { track.setPointerCapture?.(ev.pointerId); } catch (_) {}
      onSeek(ev.clientX);
    };
    track.onpointermove = (ev) => { if (state.dragging) onSeek(ev.clientX); };
    const endDrag = (ev) => {
      if (!state.dragging) return;
      state.dragging = false;
      try { track.releasePointerCapture?.(ev.pointerId); } catch (_) {}
    };
    track.onpointerup = endDrag;
    track.onpointercancel = endDrag;
  }

  function _bindLightboxVideoPlaybackEvents(video, state, syncBar, armDim, clearDim) {
    for (const evName of ["loadedmetadata", "durationchange", "timeupdate", "play", "pause", "ended", "volumechange"]) {
      video.addEventListener?.(evName, () => {
        if (evName === "loadedmetadata" && Number.isFinite(video.duration) && video.duration > 0) state.totalDur = video.duration;
        if (!state.dragging) syncBar();
        if (evName === "play") armDim();
        if (evName === "pause" || evName === "ended") clearDim();
      });
    }
  }

  function _bindLightboxCenterPlay(centerBtn, video, wake) {
    if (!centerBtn) return;
    centerBtn.onclick = (ev) => {
      ev?.stopPropagation?.();
      if (video.paused || video.ended) {
        if (video.ended) { try { video.currentTime = 0; } catch (_) {} }
        video.play?.().catch(() => root.showToast?.("Gagal memutar video bukti.", "error"));
      } else video.pause?.();
      wake();
    };
  }

  function _seekLightboxVideo(track, video, state, clientX, syncBar, wake) {
    const rect = track?.getBoundingClientRect?.();
    if (!rect || rect.width <= 0) return;
    const dur = Number.isFinite(video.duration) && video.duration > 0 ? video.duration : state.totalDur;
    const target = Math.max(0, Math.min(1, (clientX - rect.left) / rect.width)) * dur;
    if (dur > 0 && Number.isFinite(target)) { try { video.currentTime = target; } catch (_) {} }
    syncBar(target);
    wake();
  }

  function _wireVideoLightboxControls(stage, fallbackDurSec) {
    const els = {
      video: stage.querySelector(".cad-lightbox-video"),
      surface: stage.querySelector(".cad-lightbox-video-surface"),
      centerBtn: stage.querySelector(".cad-lightbox-center-play"),
      track: stage.querySelector(".cad-lightbox-progress-track"),
      fill: stage.querySelector(".cad-lightbox-progress-fill"),
      knob: stage.querySelector(".cad-lightbox-progress-knob"),
      clock: stage.querySelector(".cad-lightbox-video-clock"),
      muteBtn: stage.querySelector(".cad-lightbox-mute-btn"),
    };
    const { video, surface, centerBtn, track, muteBtn } = els;
    if (!video) return () => {};
    const state = { dimTimer: null, dragging: false, totalDur: Math.max(0, Number(fallbackDurSec) || 0) };
    const setBright = (b) => { if (centerBtn) centerBtn.style.opacity = b ? "1" : "0.16"; };
    const clearDim = () => { if (state.dimTimer) clearTimeout(state.dimTimer); setBright(true); };
    const armDim = () => {
      if (state.dimTimer) clearTimeout(state.dimTimer);
      if (video.paused || video.ended) { setBright(true); return; }
      state.dimTimer = setTimeout(() => { if (!video.paused && !video.ended) setBright(false); }, 2200);
    };
    const wake = () => { setBright(true); armDim(); };
    const syncBar = (ov = null) => _syncLightboxVideoUi(els, video, state.totalDur, ov);
    _bindLightboxCenterPlay(centerBtn, video, wake);
    if (surface) surface.onclick = wake;
    if (muteBtn) muteBtn.onclick = (ev) => { ev?.stopPropagation?.(); video.muted = !video.muted; syncBar(); wake(); };
    _bindLightboxProgressTrack(track, state, (cx) => _seekLightboxVideo(track, video, state, cx, syncBar, wake));
    _bindLightboxVideoPlaybackEvents(video, state, syncBar, armDim, clearDim);
    syncBar(0);
    video.play?.().catch(() => { setBright(true); syncBar(); });
    return () => { if (state.dimTimer) clearTimeout(state.dimTimer); try { video.pause?.(); } catch (_) {} };
  }

  function openCadMediaLightbox({ kind = "photo", url = "", title = "Media Bukti", durationSec = 0 } = {}) {
    const doc = root.document;
    if (!doc || !doc.body || !url) return;
    closeCadMediaLightbox();
    const safeSrc = _safeUrl(url);
    const safeTitle = _esc(title || "Media Bukti");
    const initDur = formatCadMediaClock(durationSec);
    const overlay = doc.createElement("div");
    overlay.id = "cad-media-lightbox";
    overlay.className = "cad-media-lightbox-backdrop";
    overlay.setAttribute("role", "dialog");
    overlay.setAttribute("aria-modal", "true");
    overlay.setAttribute("aria-label", safeTitle);

    const innerHtml = kind === "video"
      ? `<div class="cad-lightbox-video-wrap">
           <div class="cad-lightbox-video-surface">
             <video playsinline preload="metadata" src="${safeSrc}" class="cad-lightbox-video"></video>
             <button type="button" class="cad-lightbox-center-play" aria-label="Putar video">${_playSvg}</button>
           </div>
           <div class="cad-lightbox-video-bar">
             <div class="cad-lightbox-progress-track" role="slider" tabindex="0" aria-label="Posisi pemutaran video">
               <div class="cad-lightbox-progress-rail"></div>
               <div class="cad-lightbox-progress-fill" style="width:0%"></div>
               <div class="cad-lightbox-progress-knob" style="left:-3px"></div>
             </div>
             <span class="cad-lightbox-video-clock">00:00 / ${initDur}</span>
             <button type="button" class="cad-lightbox-mute-btn" aria-label="Bisukan suara video">${_volOnSvg}</button>
           </div>
         </div>`
      : `<img src="${safeSrc}" alt="${safeTitle}" class="cad-lightbox-photo" />`;

    overlay.innerHTML = `
      <div class="cad-lightbox-stage">
        <button type="button" class="cad-lightbox-close-btn" aria-label="Tutup media" title="Tutup">${_closeSvg}</button>
        <div class="cad-lightbox-content">${innerHtml}</div>
      </div>`;

    overlay.onclick = (ev) => {
      if (ev.target === overlay || ev.target === overlay.querySelector(".cad-lightbox-stage")) closeCadMediaLightbox();
    };
    const closeBtn = overlay.querySelector(".cad-lightbox-close-btn");
    if (closeBtn) closeBtn.onclick = () => closeCadMediaLightbox();
    const contentBox = overlay.querySelector(".cad-lightbox-content");
    if (contentBox) contentBox.onclick = (ev) => ev.stopPropagation?.();

    const onKeyDown = (ev) => {
      if (ev.key === "Escape") closeCadMediaLightbox();
    };
    doc.addEventListener?.("keydown", onKeyDown);
    doc.body.appendChild(overlay);
    _activeOverlay = overlay;
    const stopVideo = kind === "video" ? _wireVideoLightboxControls(overlay, durationSec) : null;
    _activeTeardown = () => {
      doc.removeEventListener?.("keydown", onKeyDown);
      stopVideo?.();
    };
  }

  function bindCadMediaThumbEvents() {
    const doc = root.document;
    if (!doc) return;
    for (const btn of doc.querySelectorAll?.(".cad-media-thumb-btn") || []) {
      btn.onclick = () => {
        const kind = btn.getAttribute("data-media-kind") || "photo";
        const url = btn.getAttribute("data-media-url") || "";
        const title = btn.getAttribute("data-media-title") || "Media Bukti";
        const durSec = parseCadDurationSeconds(btn.getAttribute("data-media-dur"));
        openCadMediaLightbox({ kind, url, title, durationSec: durSec });
      };
    }
  }

  const api = {
    formatCadMediaClock,
    parseCadDurationSeconds,
    openCadMediaLightbox,
    closeCadMediaLightbox,
    bindCadMediaThumbEvents,
  };
  root.CadMediaLightbox = api;
  root.openCadMediaLightbox = openCadMediaLightbox;
  root.closeCadMediaLightbox = closeCadMediaLightbox;
  root.bindCadMediaThumbEvents = bindCadMediaThumbEvents;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

