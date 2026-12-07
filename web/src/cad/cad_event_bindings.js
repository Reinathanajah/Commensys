/** CAD Command Center DOM Event Listeners Orchestrator. */
function bindModalEvents(selected) {
  if (typeof window !== "undefined" && window.CadTriageBindings?.bindHitlActionButtons) {
    window.CadTriageBindings.bindHitlActionButtons(selected, {
      render,
      onOpenModal: () => { showTriageModal = true; render(); },
      onCloseModal: () => { showTriageModal = false; render(); },
    });
  }
}

function bindActionEvents(_selected) {}

function _fmtAudioTime(sec) {
  const s = Math.max(0, Math.floor(Number(sec) || 0));
  return `${String(Math.floor(s / 60)).padStart(2, "0")}:${String(s % 60).padStart(2, "0")}`;
}

function _parseDurStr(raw) {
  if (typeof raw === "number" && Number.isFinite(raw) && raw > 0) return raw;
  const text = String(raw || "").trim();
  if (!text) return 0;
  if (text.includes(":")) {
    const parts = text.split(":").map(Number);
    if (parts.length === 2 && Number.isFinite(parts[0]) && Number.isFinite(parts[1])) return Math.max(0, parts[0] * 60 + parts[1]);
    if (parts.length === 3 && parts.every(Number.isFinite)) return Math.max(0, parts[0] * 3600 + parts[1] * 60 + parts[2]);
  }
  const match = text.match(/(\d+(?:\.\d+)?)/);
  return match ? Math.max(0, Number(match[1])) : 0;
}

const _cadWaveformCache = new Map();

function _computeVoiceBarHeights(pcm, count) {
  const buckets = new Array(count).fill(0);
  let maxE = 0;
  for (let b = 0; b < count; b++) {
    const s = Math.floor((b * pcm.length) / count), e = Math.max(s + 1, Math.floor(((b + 1) * pcm.length) / count));
    const step = Math.max(1, Math.floor((e - s) / 256));
    let sumSq = 0, peak = 0, n = 0;
    for (let i = s; i < e; i += step) {
      const v = Math.abs(pcm[i]);
      sumSq += v * v;
      if (v > peak) peak = v;
      n++;
    }
    buckets[b] = (n > 0 ? Math.sqrt(sumSq / n) : 0) * 0.72 + peak * 0.28;
    if (buckets[b] > maxE) maxE = buckets[b];
  }
  const floor = Math.min(0.012, maxE * 0.14), span = Math.max(1e-4, maxE - floor);
  return buckets.map((v) => Math.round(4 + Math.pow(Math.max(0, Math.min(1, (v - floor) / span)), 0.76) * 18));
}

async function _closeAudioCtxSafe(ctx) {
  if (!ctx || ctx.state === "closed") return;
  try { await ctx.close(); } catch (err) { console.debug?.("[CADAudio] close skipped:", err?.message || err); }
}

function _applyVoiceHeights(barEls, heights) {
  for (let i = 0; i < barEls.length && i < heights.length; i++) barEls[i].style.height = `${heights[i]}px`;
}

async function _decodeVoiceAudio(srcUrl, barCount) {
  const AudioCtx = window.AudioContext || window.webkitAudioContext;
  if (!AudioCtx || typeof fetch !== "function") return null;
  let ctx = null;
  try {
    const resp = await fetch(srcUrl, { credentials: "include" });
    if (!resp.ok) return null;
    const ab = await resp.arrayBuffer();
    if (!ab || ab.byteLength < 32) return null;
    ctx = new AudioCtx();
    const decoded = await ctx.decodeAudioData(ab.slice(0));
    const heights = _computeVoiceBarHeights(decoded.getChannelData(0), barCount);
    const dur = Number.isFinite(decoded.duration) && decoded.duration > 0 ? decoded.duration : 0;
    return { heights, duration: dur };
  } catch (err) {
    console.warn?.("[CADAudio] Waveform decode skipped:", err?.message || err);
    return null;
  } finally {
    await _closeAudioCtxSafe(ctx);
  }
}

async function _hydrateRealCadVoiceBars(row, srcUrl, onDurationDecoded) {
  if (!srcUrl || typeof window === "undefined" || typeof row.querySelectorAll !== "function") return;
  const barEls = row.querySelectorAll(".cad-voice-bar");
  if (!barEls?.length) return;
  const cached = _cadWaveformCache.get(srcUrl);
  if (cached) {
    _applyVoiceHeights(barEls, cached.heights || cached);
    if (cached.duration > 0) onDurationDecoded?.(cached.duration);
    return;
  }
  const result = await _decodeVoiceAudio(srcUrl, barEls.length);
  if (!result) return;
  _cadWaveformCache.set(srcUrl, result);
  _applyVoiceHeights(barEls, result.heights);
  if (result.duration > 0) onDurationDecoded?.(result.duration);
}

function _syncCadWaveformProgress(row, pct) {
  if (!row || typeof row.querySelectorAll !== "function") return;
  const barEls = row.querySelectorAll(".cad-voice-bar");
  if (!barEls || !barEls.length) return;
  const cutoff = (Math.max(0, Math.min(100, Number(pct) || 0)) / 100) * barEls.length;
  for (let i = 0; i < barEls.length; i++) barEls[i].classList?.toggle?.("is-played", i < cutoff);
}

function _pauseOtherVoiceAudios(currentAudio) {
  for (const other of document.querySelectorAll(".cad-voice-audio")) {
    if (other !== currentAudio && !other.paused) other.pause();
  }
}

function _syncVoiceRowUi(row, btn, audio, scrub, clock, totalSec, playHtml, pauseHtml, overrideCur = null) {
  const playing = !audio.paused && !audio.ended;
  btn.setAttribute("data-playing", String(playing));
  btn.innerHTML = playing ? pauseHtml : playHtml;
  const tot = totalSec();
  const cur = overrideCur != null ? overrideCur : (Number.isFinite(audio.currentTime) ? audio.currentTime : 0);
  const pct = tot > 0 ? Math.min(100, Math.max(0, Math.round((cur / tot) * 100))) : 0;
  if (scrub && tot > 0) scrub.value = String(pct);
  _syncCadWaveformProgress(row, pct);
  if (clock) {
    const durSec = tot > 0 ? tot : _parseDurStr(clock.getAttribute("data-fallback-dur"));
    const showPos = overrideCur != null || playing || (cur > 0 && !audio.ended);
    clock.textContent = _fmtAudioTime(showPos ? cur : durSec);
  }
}

function _bindVoiceTrackDrag(track, state, seekToPct) {
  if (!track) return;
  const pctFromX = (x) => {
    const rect = track.getBoundingClientRect?.();
    return rect && rect.width > 0 ? Math.max(0, Math.min(100, ((x - rect.left) / rect.width) * 100)) : 0;
  };
  track.onpointerdown = (ev) => {
    state.isDragging = true;
    try { track.setPointerCapture?.(ev.pointerId); } catch (_) {}
    seekToPct(pctFromX(ev.clientX));
  };
  track.onpointermove = (ev) => { if (state.isDragging) seekToPct(pctFromX(ev.clientX)); };
  const endDrag = (ev) => {
    if (!state.isDragging) return;
    state.isDragging = false;
    try { track.releasePointerCapture?.(ev.pointerId); } catch (_) {}
  };
  track.onpointerup = endDrag;
  track.onpointercancel = endDrag;
}

function _applyVoiceSeek(audio, state, targetSec) {
  if ((audio.readyState ?? 1) >= 1) {
    try { audio.currentTime = targetSec; } catch (_) { state.pendingSeekSec = targetSec; }
  } else {
    state.pendingSeekSec = targetSec;
    try { audio.load?.(); } catch (_) {}
  }
}

function _bindVoicePlayToggle(btn, audio) {
  btn.onclick = () => {
    if (audio.paused || audio.ended) {
      _pauseOtherVoiceAudios(audio);
      if (audio.ended) { try { audio.currentTime = 0; } catch (_) {} }
      audio.play?.().catch((err) => showToast?.(`Gagal memutar Voice Note${err?.name ? ` (${err.name})` : ""}.`, "error"));
    } else audio.pause();
  };
}

function _bindVoiceAudioEvents(audio, state, syncUi) {
  const onEvent = () => {
    if (state.pendingSeekSec != null && (audio.readyState ?? 1) >= 1) {
      const target = state.pendingSeekSec;
      state.pendingSeekSec = null;
      try { audio.currentTime = target; } catch (_) {}
    }
    if (!state.isDragging) syncUi();
  };
  for (const ev of ["loadedmetadata", "canplay", "durationchange", "timeupdate", "play", "pause", "ended"]) {
    audio.addEventListener?.(ev, onEvent);
  }
}

function _bindVoiceRow(row, playHtml, pauseHtml) {
  const btn = row.querySelector(".btn-cad-voice-toggle"), audio = row.querySelector(".cad-voice-audio");
  const track = row.querySelector(".cad-voice-waveform-track");
  const scrub = row.querySelector(".cad-voice-scrubber"), clock = row.querySelector(".cad-voice-clock");
  if (!btn || !audio) return;
  const state = { fallbackDur: _parseDurStr(clock?.getAttribute("data-fallback-dur")), pendingSeekSec: null, isDragging: false };
  const totalSec = () => (Number.isFinite(audio.duration) && audio.duration > 0 ? audio.duration : state.fallbackDur);
  const syncUi = (ov = null) => _syncVoiceRowUi(row, btn, audio, scrub, clock, totalSec, playHtml, pauseHtml, ov);
  const seekToPct = (rawPct) => {
    const pct = Math.max(0, Math.min(100, Number(rawPct) || 0));
    const tot = totalSec();
    const targetSec = tot > 0 ? (pct / 100) * tot : 0;
    if (scrub) scrub.value = String(Math.round(pct));
    _syncCadWaveformProgress(row, pct);
    if (clock) clock.textContent = _fmtAudioTime(targetSec);
    if (tot > 0) _applyVoiceSeek(audio, state, targetSec);
  };
  _bindVoicePlayToggle(btn, audio);
  if (scrub) { scrub.oninput = () => seekToPct(scrub.value); scrub.onchange = () => seekToPct(scrub.value); }
  _bindVoiceTrackDrag(track, state, seekToPct);
  _bindVoiceAudioEvents(audio, state, syncUi);
  _hydrateRealCadVoiceBars(row, audio.getAttribute?.("src") || audio.src || "", (decodedDur) => {
    if (decodedDur > 0 && !(Number.isFinite(audio.duration) && audio.duration > 0)) {
      state.fallbackDur = decodedDur;
      if (!state.isDragging) syncUi();
    }
  });
}

function bindVoicePlayerEvents() {
  if (typeof document === "undefined") return;
  const playHtml = typeof iconSvg === "function" ? iconSvg("Play", "w-4 h-4") : "▶";
  const pauseHtml = typeof iconSvg === "function" ? iconSvg("Pause", "w-4 h-4") : "❚❚";
  for (const row of document.querySelectorAll(".cad-voice-inline-row")) {
    _bindVoiceRow(row, playHtml, pauseHtml);
  }
}

function bindEvents(selected) {
  bindQueueEvents();
  if (typeof bindLocationFilterEvents === "function") bindLocationFilterEvents();
  bindInlineLevelEvents();
  bindInlineStatusEvents();
  bindInlineDbscanEvents();
  bindModalEvents(selected);
  bindActionEvents(selected);
  bindPresenceHoverEvents();
  bindCoordinateEvents(selected);
  bindReportedAccountEvents();
  if (typeof bindFindUserEvents === "function") bindFindUserEvents();
  if (typeof bindBroadcastMessageEvents === "function") bindBroadcastMessageEvents();
  if (typeof bindDirectMessageEvents === "function") bindDirectMessageEvents();
  bindContactUnmaskEvents(selected);
  if (typeof bindReporterCallEvents === "function") bindReporterCallEvents();
  if (typeof bindReporterProfileEvents === "function") bindReporterProfileEvents();
  if (typeof bindTicketVolunteersEvents === "function") bindTicketVolunteersEvents();
  if (typeof bindSecurityAndTopologyEvents === "function") bindSecurityAndTopologyEvents();
  if (typeof bindCadMediaThumbEvents === "function") bindCadMediaThumbEvents();
  bindVoicePlayerEvents();
  if (typeof window !== "undefined") window.CadVoiceCall?.syncDockedOverlays?.();
}

if (typeof window !== "undefined") {
  window.bindModalEvents = bindModalEvents;
  window.bindActionEvents = bindActionEvents;
  window.bindEvents = bindEvents;
}
