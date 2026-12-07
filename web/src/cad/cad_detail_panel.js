/** CAD Command Center Right-Hand Detail Panel Orchestrator. */
function _dpEsc(value) { return typeof escapeHtml === "function" ? escapeHtml(value) : String(value ?? ""); }
function _dpUrl(value) {
  if (typeof authorizeMediaUrl === "function") return authorizeMediaUrl(value);
  return typeof sanitizeUrl === "function" ? sanitizeUrl(value) : String(value || "#");
}

function _buildInitialVoiceBarsHtml(seedStr, count = 48) {
  let seed = 0;
  const s = String(seedStr || "voice");
  for (let i = 0; i < s.length; i++) seed = (seed * 31 + s.charCodeAt(i)) & 0x7fffffff;
  const bars = [];
  for (let i = 0; i < count; i++) {
    const h = Math.round(Math.max(4, Math.min(22, 5 + Math.abs(Math.sin((i + seed) * 0.58)) * 13 + (i % 4) * 1.6)));
    bars.push(`<span class="cad-voice-bar" data-bar-idx="${i}" style="height:${h}px"></span>`);
  }
  return bars.join("");
}

function _parseVoiceDurationSec(raw) {
  if (typeof raw === "number" && Number.isFinite(raw) && raw > 0) return raw;
  const text = String(raw ?? "").trim();
  if (!text) return 0;
  if (text.includes(":")) {
    const parts = text.split(":").map((p) => Number(p.trim()));
    if (parts.length === 2 && parts.every(Number.isFinite)) return Math.max(0, parts[0] * 60 + parts[1]);
    if (parts.length === 3 && parts.every(Number.isFinite)) return Math.max(0, parts[0] * 3600 + parts[1] * 60 + parts[2]);
  }
  const m = text.match(/(\d+(?:\.\d+)?)/);
  return m ? Math.max(0, Number(m[1])) : 0;
}

function _fmtVoiceClock(sec) {
  const s = Math.max(0, Math.floor(Number(sec) || 0));
  return `${String(Math.floor(s / 60)).padStart(2, "0")}:${String(s % 60).padStart(2, "0")}`;
}

function renderVoiceNoteSection(inc) {
  if (!inc.isVoiceNote && !inc.voiceUrl) return "";
  const durSec = _parseVoiceDurationSec(inc.voiceDuration);
  const fmtDur = _fmtVoiceClock(durSec);
  const durationText = durSec > 0 ? `${fmtDur}` : "Audio terlampir";
  const playIcon = typeof iconSvg === "function" ? iconSvg("Play", "w-4 h-4") : "▶";
  const srcUrl = inc.voiceUrl ? _dpUrl(inc.voiceUrl) : "";
  const barsHtml = _buildInitialVoiceBarsHtml(inc.voiceUrl || inc.id || fmtDur, 48);
  const playerHtml = inc.voiceUrl
    ? `<div class="cad-voice-inline-row flex items-center gap-2.5 bg-transparent border-0 p-0">
         <button type="button" class="btn-cad-voice-toggle p-1 text-gray-900 hover:text-black cursor-pointer shrink-0 bg-transparent border-0" aria-label="Putar catatan suara" data-playing="false">${playIcon}</button>
         <div class="cad-voice-waveform-track relative flex-1 h-7 flex items-center cursor-pointer select-none" data-voice-bars="48">
           <div class="cad-voice-bars-row w-full h-7 flex items-center justify-between gap-[2px] pointer-events-none">${barsHtml}</div>
           <input type="range" class="cad-voice-scrubber absolute inset-0 w-full h-full opacity-0 cursor-pointer m-0" min="0" max="100" step="0.5" value="0" aria-label="Posisi audio" />
         </div>
         <span class="cad-voice-clock text-xs text-gray-900 shrink-0 select-text" style="font-variant-numeric: tabular-nums;" data-fallback-dur="${_dpEsc(fmtDur)}">${_dpEsc(fmtDur)}</span>
         <audio controls preload="metadata" src="${srcUrl}" class="cad-voice-audio" style="display: none;"></audio>
       </div>`
    : `<div class="text-xs text-gray-600 py-1">Audio rekaman belum tersedia (${durationText}).</div>`;
  return `
    <div class="space-y-1.5">
      <div class="cad-strip-black cad-navy-surface text-white px-3.5 py-1.5 rounded-md flex items-center justify-between">
        <h4 class="font-['Plus_Jakarta_Sans',sans-serif] font-bold text-white text-sm tracking-tight text-left">Voice Note</h4>
      </div>
      <div class="pt-1">${playerHtml}</div>
    </div>
  `;
}

function renderDetailPanel(inc) {
  return `
    <div class="space-y-5 text-gray-900 font-['Inter',sans-serif]">
      ${renderPhotoSection(inc)}
      ${renderVoiceNoteSection(inc)}
      ${renderNarrativeSection(inc)}
      ${renderModelScoreSection(inc)}
    </div>
  `;
}

if (typeof window !== "undefined") {
  window.renderVoiceNoteSection = renderVoiceNoteSection;
  window.renderDetailPanel = renderDetailPanel;
}
