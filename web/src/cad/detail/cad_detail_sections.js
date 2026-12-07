/** CAD Detail Panel Sub-sections (Photo, Narrative, Contact, Coordinate, Model Score). */
function _dpEscSec(value) { return typeof escapeHtml === "function" ? escapeHtml(value) : String(value ?? ""); }
function _dpUrlSec(value) {
  if (typeof authorizeMediaUrl === "function") return authorizeMediaUrl(value);
  return typeof sanitizeUrl === "function" ? sanitizeUrl(value) : String(value || "#");
}

function _renderDetailSectionHeader(title, rightHtml = "", extraClasses = "") {
  const cls = extraClasses ? ` ${extraClasses}` : "";
  return `<div class="cad-strip-black cad-navy-surface text-white px-3.5 py-1.5 rounded-md flex items-center justify-between${cls}"><h4 class="font-['Plus_Jakarta_Sans',sans-serif] font-bold text-white text-sm tracking-tight text-left">${title}</h4>${rightHtml}</div>`;
}

function _fmtThumbDuration(rawSec) {
  const num = Number(rawSec);
  if (!Number.isFinite(num) || num <= 0) return "";
  const total = Math.floor(num);
  return `${String(Math.floor(total / 60)).padStart(2, "0")}:${String(total % 60).padStart(2, "0")}`;
}

function renderPhotoSection(inc) {
  const items = Array.isArray(inc.mediaItems) && inc.mediaItems.length
    ? inc.mediaItems
    : [
        ...(inc.photoUrl ? [{ kind: "photo", url: inc.photoUrl }] : []),
        ...(inc.videoUrl && inc.videoUrl !== inc.photoUrl ? [{ kind: "video", url: inc.videoUrl }] : []),
      ];
  if (!items.length) return "";
  const hasPhoto = items.some((m) => m.kind !== "video");
  const hasVideo = items.some((m) => m.kind === "video");
  const sectionTitle = hasPhoto && hasVideo ? "Foto & Video" : (hasVideo ? "Video" : "Foto");
  const playTri = '<svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M8 5.14v14l11-7-11-7Z"/></svg>';
  const camIcon = '<svg width="10" height="10" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><rect x="2" y="6" width="14" height="12" rx="2"/><path d="m17 10 5-3v10l-5-3v-4Z"/></svg>';
  const mediaHtml = items.map((m, idx) => {
    const rawUrl = String(m.url || "").trim();
    if (!rawUrl) return "";
    const src = _dpUrlSec(rawUrl);
    const title = m.file_name || inc.title || "Media Bukti";
    if (m.kind === "video") {
      const durSec = Number(m.duration_s) || 0;
      const durLabel = _fmtThumbDuration(durSec);
      return `<button type="button" class="cad-media-thumb-btn is-video" data-media-idx="${idx}" data-media-kind="video" data-media-url="${_dpEscSec(rawUrl)}" data-media-title="${_dpEscSec(title)}" data-media-dur="${durSec > 0 ? durSec : ""}" aria-label="Putar video bukti ${_dpEscSec(title)}" title="Putar video">
        <video muted playsinline preload="metadata" src="${src}#t=0.1" class="w-full h-full object-cover opacity-70 pointer-events-none"></video>
        <span class="cad-media-video-play">${playTri}</span>
        ${durLabel ? `<span class="cad-media-video-dur">${camIcon}<span>${durLabel}</span></span>` : `<span class="cad-media-video-dur">${camIcon}<span>Video</span></span>`}
      </button>`;
    }
    return `<button type="button" class="cad-media-thumb-btn is-photo" data-media-idx="${idx}" data-media-kind="photo" data-media-url="${_dpEscSec(rawUrl)}" data-media-title="${_dpEscSec(title)}" aria-label="Perbesar foto bukti ${_dpEscSec(title)}" title="Lihat foto">
      <img src="${src}" alt="${_dpEscSec(title)}" class="w-full h-full object-cover block" loading="lazy" />
    </button>`;
  }).filter(Boolean).join("");
  if (!mediaHtml) return "";
  return `
    <div class="space-y-1.5">
      ${_renderDetailSectionHeader(sectionTitle)}
      <div class="pt-1 flex flex-wrap gap-2.5">${mediaHtml}</div>
    </div>
  `;
}

function renderNarrativeSection(inc) {
  return `
    <div class="space-y-1.5">
      ${_renderDetailSectionHeader("Narasi")}
      <p class="text-xs text-gray-900 font-normal not-italic leading-relaxed pt-0.5" style="font-family: Arial, 'Inter', -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif; color: #000000; font-style: normal; font-weight: 400;">${_dpEscSec(inc.narrative)}</p>
      ${inc.voiceTranscript ? `<p data-voice-transcript="true" class="text-xs text-emerald-900 bg-emerald-50 border border-emerald-200 rounded-md px-2.5 py-1.5 mt-1"><span class="font-bold">Transkripsi Suara:</span> ${_dpEscSec(inc.voiceTranscript)}</p>` : ""}
    </div>
  `;
}

function renderContactSection(inc) {
  const isUnmasked = unmaskedContactTicketIds.has(inc.id);
  const resolved = (typeof window !== "undefined" ? window.__unmaskedContacts : null)?.get?.(inc.id);
  const rawContact = resolved?.reporter_phone || resolved?.reporter_email || inc.reporterContact || null;
  const displayContact = isUnmasked ? _dpEscSec(rawContact || "Tidak tercantum") : '<span class="text-sm text-gray-500 italic">Tersamar (Klik Buka · Audit Log)</span>';
  const eyeSvg = isUnmasked
    ? `<svg xmlns="http://www.w3.org/2000/svg" class="w-3.5 h-3.5 text-emerald-400" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M15 12a3 3 0 11-6 0 3 3 0 016 0z"/><path stroke-linecap="round" stroke-linejoin="round" d="M2.458 12C3.732 7.943 7.523 5 12 5c4.478 0 8.268 2.943 9.542 7-1.274 4.057-5.064 7-9.542 7-4.477 0-8.268-2.943-9.542-7z"/></svg>`
    : `<svg xmlns="http://www.w3.org/2000/svg" class="w-3.5 h-3.5 text-white" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2"><path stroke-linecap="round" stroke-linejoin="round" d="M13.875 18.825A10.05 10.05 0 0112 19c-4.478 0-8.268-2.943-9.543-7a9.97 9.97 0 011.563-3.029m5.858.908a3 3 0 114.243 4.243M9.878 9.878l4.242 4.242M9.88 9.88l-3.29-3.29m7.532 7.532l3.29 3.29M3 3l18 18"/></svg>`;
  const btnHtml = `
    <button id="btn-toggle-unmask-contact" data-id="${_dpEscSec(inc.id)}" type="button" title="${isUnmasked ? 'Kontak terverifikasi (Tercatat di Audit Log)' : 'Buka nomor kontak (Wajib Audit Log)'}" class="cad-icon-btn-dark p-1 hover:bg-white/10 rounded transition-colors cursor-pointer flex items-center gap-1 text-[11px] font-semibold text-white">
      ${eyeSvg}<span class="text-[10px]">${isUnmasked ? 'Tutup' : 'Buka'}</span>
    </button>
  `;
  return `
    <div class="space-y-1.5">
      ${_renderDetailSectionHeader("Reporter Contact", btnHtml)}
      <div class="text-xl font-normal text-gray-900 font-mono tracking-wider tabular-nums pt-0.5">${displayContact}</div>
    </div>
  `;
}

function renderCoordinateSection(inc, isCartesianActive) {
  const color = "#ffffff";
  const cursorSvg = `<svg viewBox="0 0 24 24" class="w-4 h-4 transition-all" style="fill: ${isCartesianActive ? "#38bdf8" : "none"}; stroke: ${color}; stroke-width: 2.2; stroke-linecap: round; stroke-linejoin: round;"><path d="M4.037 4.688a.495.495 0 0 1 .651-.651l16 6.5a.5.5 0 0 1-.063.947l-6.124 1.58a2 2 0 0 0-1.438 1.435l-1.579 6.126a.5.5 0 0 1-.947.063z" /></svg>`;
  const btnHtml = `<button id="btn-toggle-cartesian-axis" type="button" data-id="${_dpEscSec(inc.id)}" title="${isCartesianActive ? "Nonaktifkan sumbu kartesius & aktifkan scroll peta" : "Tampilkan sumbu X-Y kartesius pada peta"}" class="cad-icon-btn-dark p-0.5 rounded bg-transparent border-0 cursor-pointer transition-transform hover:scale-115 active:scale-95 flex items-center justify-center">${cursorSvg}</button>`;
  return `
    <div class="space-y-1.5">
      ${_renderDetailSectionHeader("Coordinate", btnHtml)}
      <div class="flex items-center justify-between pt-0.5">
        <span class="text-base font-semibold text-gray-900 font-mono tracking-wide tabular-nums">${Number(inc.lat).toFixed(6)}, ${Number(inc.lng).toFixed(6)}</span>
        <button id="btn-copy-incident-coord" type="button" class="text-xs font-semibold text-[#0284c7] hover:text-[#0369a1] underline cursor-pointer select-none" data-coord="${Number(inc.lat).toFixed(6)}, ${Number(inc.lng).toFixed(6)}" title="Salin koordinat presisi">Salin</button>
      </div>
      <div class="text-[11px] text-gray-600 font-mono flex flex-wrap items-center gap-2">
        ${inc.accuracyMeters != null ? `<span>&plusmn;${Math.round(Number(inc.accuracyMeters))}m</span>` : ""}
        ${inc.locationSource ? `<span class="px-1.5 py-0.5 rounded bg-slate-100 text-slate-700">${_dpEscSec(inc.locationSource)}</span>` : ""}
        ${Array.isArray(inc.offeredToList) && inc.offeredToList.length ? `<span class="text-sky-700">Ditawarkan: ${_dpEscSec(inc.offeredToList.join(", "))}</span>` : ""}
        ${Array.isArray(inc.acceptedVolunteerIds) && inc.acceptedVolunteerIds.length ? `<span class="text-emerald-700 font-semibold">Aktif: ${_dpEscSec(inc.acceptedVolunteerIds.join(", "))}</span>` : ""}
      </div>
    </div>
  `;
}

function _renderInlineMarkdownHtml(raw) {
  return _dpEscSec(raw)
    .replace(/\*\*([^*\n]+)\*\*/g, '<strong class="font-bold text-gray-900">$1</strong>')
    .replace(/\*([^*\n]+)\*/g, '<em class="italic">$1</em>');
}

function renderModelScoreSection(inc) {
  const isPending = String(inc?.triageStatus || "pending").toLowerCase() === "pending";
  const raw = inc.aiConfidence ?? inc.layaAdvice?.confidence ?? null;
  const hasScore = raw !== null && raw !== undefined && !Number.isNaN(Number(raw));
  const score = hasScore ? Math.round(Number(raw) * 100) : null;
  const circumference = 251.327;
  const strokeOffset = (circumference - (circumference * Math.min(100, Math.max(0, score ?? 0))) / 100).toFixed(2);
  const modelVersion = _dpEscSec(inc.aiModelVersion || inc.layaAdvice?.model_version || "Menunggu Laya");
  const modelMeta = [modelVersion, inc.layaAdvice?.routing_model ? _dpEscSec(inc.layaAdvice.routing_model) : null, inc.layaAdvice?.truncated ? "Truncated" : null].filter(Boolean).join(" · ");
  const rawModelResponse = inc.aiRationale || inc.layaAdvice?.rationale || "Menunggu hasil analisis multimodal Laya atau verifikasi manual operator.";
  const modelResponseHtml = _renderInlineMarkdownHtml(rawModelResponse);
  const responseBlockHtml = isPending
    ? `<div data-laya-loading-buffer="true" class="flex items-center gap-2 rounded-md border border-amber-200 bg-amber-50/80 px-2.5 py-2 text-xs text-amber-900"><span class="inline-block w-3.5 h-3.5 rounded-full border-2 border-amber-600 border-t-transparent animate-spin shrink-0"></span><span class="font-medium animate-pulse">${modelResponseHtml}</span></div>`
    : `<p class="text-xs sm:text-[12.5px] text-gray-800 font-['Inter',sans-serif] leading-relaxed text-justify pt-0.5">${modelResponseHtml}</p>`;
  return `
    <div class="space-y-2" data-detail-laya-state="${_dpEscSec(isPending ? "pending" : (inc.triageStatus || "completed"))}" data-laya-model-meta="${modelMeta}">
      ${_renderDetailSectionHeader("Skor Model")}
      <div class="flex items-start gap-3.5 pt-1">
        <div class="relative w-20 h-20 shrink-0 flex items-center justify-center">
          <svg class="w-full h-full transform ${isPending ? "animate-pulse" : ""}" viewBox="0 0 100 100">
            <defs><linearGradient id="score-grad-${_dpEscSec(inc.id)}" x1="0%" y1="100%" x2="100%" y2="0%"><stop offset="0%" stop-color="#b42318" /><stop offset="50%" stop-color="#ea580c" /><stop offset="100%" stop-color="#16a34a" /></linearGradient></defs>
            <circle cx="50" cy="50" r="40" stroke="#f1f5f9" stroke-width="7" fill="none" />
            <circle cx="50" cy="50" r="40" stroke="url(#score-grad-${_dpEscSec(inc.id)})" stroke-width="7" stroke-linecap="round" fill="none" stroke-dasharray="${circumference}" stroke-dashoffset="${strokeOffset}" transform="rotate(-90 50 50)" class="transition-all duration-700 ease-out" />
          </svg>
          <div class="absolute inset-0 flex flex-col items-center justify-center select-none pointer-events-none">
            <span class="font-['Plus_Jakarta_Sans',sans-serif] font-bold text-xl tracking-tight text-gray-900 leading-none">${score !== null ? score : "--"}</span>
            <span class="text-[9px] font-semibold text-gray-400 font-['Plus_Jakarta_Sans',sans-serif] mt-0.5 tracking-wider">/100</span>
          </div>
        </div>
        <div class="flex-1 min-w-0 space-y-1">
          <h5 class="font-['Plus_Jakarta_Sans',sans-serif] font-semibold text-gray-800 text-xs tracking-tight text-left">Model Response</h5>
          <div class="border-t border-gray-200"></div>
          ${responseBlockHtml}
        </div>
      </div>
    </div>
  `;
}

if (typeof window !== "undefined") {
  window.renderPhotoSection = renderPhotoSection;
  window.renderNarrativeSection = renderNarrativeSection;
  window.renderContactSection = renderContactSection;
  window.renderCoordinateSection = renderCoordinateSection;
  window.renderModelScoreSection = renderModelScoreSection;
}
