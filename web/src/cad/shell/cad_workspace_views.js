/** CAD Command Center Header Ribbon & Queue Column Renderers. */
function renderHeaderRibbon() {
  return `
    <header role="banner" style="background-color: #102A54; color: #ffffff;" class="cad-header-bar cad-navy-surface text-white px-8 flex items-center justify-start border-b cad-navy-border select-none">
      <span class="cad-header-brand font-['Plus_Jakarta_Sans',sans-serif] font-normal text-white tracking-tight" style="font-weight: 400;">Commensys</span>
    </header>
  `;
}

function renderLevelFilterOptions(activeFilter) {
  const norm = String(activeFilter || "all").trim();
  const isAll = !norm || norm.toLowerCase() === "all";
  return ["all", "Emergency", "Urgent", "Moderate", "Normal"]
    .map((lvl) => {
      const selected = lvl === "all" ? isAll : (!isAll && isLevelMatching(lvl, norm));
      return `<option value="${lvl}" ${selected ? "selected" : ""}>${lvl === "all" ? "Semua Level" : lvl}</option>`;
    })
    .join("");
}

function renderQueueFilters() {
  const esc = typeof escapeHtml === "function" ? escapeHtml : (v) => String(v ?? "");
  const activeClass = activeStatusFilter === "active"
    ? "cad-pill-navy text-white font-bold shadow-xs"
    : "bg-white text-gray-700 border-gray-300 hover:bg-gray-50";
  const archiveClass = activeStatusFilter === "archive"
    ? "cad-pill-navy text-white font-bold shadow-xs"
    : "bg-white text-gray-700 border-gray-300 hover:bg-gray-50";
  return `
    <div class="p-3 border-b border-gray-200 bg-white space-y-2.5 font-['Plus_Jakarta_Sans',sans-serif]">
      <div class="relative">
        <div class="absolute inset-y-0 left-0 pl-2.5 flex items-center pointer-events-none text-gray-400">${iconSvg("Search", "w-3.5 h-3.5 text-gray-400")}</div>
        <input id="input-admin-search" type="text" value="${esc(searchQuery)}" placeholder="Cari insiden, tiket, kata kunci... (Ctrl+F atau /)" class="w-full bg-white border border-gray-300 rounded px-2.5 pl-8 py-1.5 text-xs text-gray-800 placeholder-gray-400 focus:outline-none focus:border-blue-500 font-['Plus_Jakarta_Sans',sans-serif]" />
      </div>
      <div class="flex items-center gap-1.5 text-xs font-['Plus_Jakarta_Sans',sans-serif]">
        <button id="btn-filter-active" type="button" class="px-2.5 py-1 rounded text-xs font-semibold cursor-pointer border transition-colors ${activeClass}">Aktif</button>
        <button id="btn-filter-archive" type="button" class="px-2.5 py-1 rounded text-xs font-semibold cursor-pointer border transition-colors ${archiveClass}">Arsip</button>
        <div class="flex-1 min-w-0">
          <select id="select-level-filter" aria-label="Filter Level Insiden" class="w-full bg-white border border-gray-300 text-gray-700 text-xs rounded px-2 py-1 font-semibold focus:outline-none focus:border-blue-500 cursor-pointer font-['Plus_Jakarta_Sans',sans-serif]">
            ${renderLevelFilterOptions(activeLevelFilter)}
          </select>
        </div>
      </div>
    </div>
  `;
}

function renderQueueCountBox(count) {
  const safeCount = Math.max(0, Math.round(Number(count) || 0));
  return `
    <div id="cad-queue-count-box" class="cad-queue-count-box bg-white px-4 py-3.5 border-b border-gray-200 flex items-baseline justify-start gap-2 select-none" aria-label="Jumlah laporan: ${safeCount} Tickets">
      <span id="cad-queue-count-value" data-target-count="${safeCount}" class="cad-queue-count-num font-['Plus_Jakarta_Sans',sans-serif] font-bold tracking-tight leading-none text-gray-900" aria-hidden="true">${safeCount}</span>
      <span class="cad-queue-count-unit font-['Arial',sans-serif] text-sm font-normal text-gray-900 leading-none" style="font-family: Arial, sans-serif;">Tickets</span>
    </div>
  `;
}

const MAX_QUEUE_DEPTH = 15;

function renderQueueColumn(incidents, selected, allIncidents) {
  let visibleIncidents = incidents.slice(0, MAX_QUEUE_DEPTH);
  if (selected && incidents.length > MAX_QUEUE_DEPTH && !visibleIncidents.some((i) => i.id === selected.id) && incidents.some((i) => i.id === selected.id)) {
    visibleIncidents = [...incidents.slice(0, MAX_QUEUE_DEPTH - 1), selected];
  }
  const listHtml = visibleIncidents.length === 0
    ? `<div class="p-6 text-center text-xs text-gray-400 font-['Plus_Jakarta_Sans',sans-serif]">Semua laporan dalam filter ini telah tertangani.</div>`
    : visibleIncidents.map((inc) => renderTicketCard(inc, selected && selected.id === inc.id, expandedTicketIds.has(inc.id), editingLevelTicketIds.has(inc.id), editingStatusTicketIds.has(inc.id), editingDbscanTicketIds.has(inc.id), allIncidents, typeof editingPurgeTicketIds !== "undefined" && editingPurgeTicketIds.has(inc.id))).join("");
  const qOpen = (typeof window !== "undefined" && window.CadMotion?.initialOpenAttr?.("queue", true)) || "true";
  return `
    <div class="px-3.5 py-2.5 border-b border-gray-200 bg-white flex items-center">
      <h1 class="text-xs font-bold text-gray-900 tracking-tight font-['Plus_Jakarta_Sans',sans-serif] uppercase">Antrean Laporan</h1>
    </div>
    ${renderQueueFilters()}
    ${renderQueueCountBox(incidents.length)}
    ${typeof renderLocationRadiusPanel === "function" ? renderLocationRadiusPanel() : ""}
    <div id="cad-queue-acc" class="cad-acc cad-acc-flex flex-1 min-h-0 bg-white" data-acc-key="queue" data-open="${qOpen}">
      <div class="cad-acc-inner cad-acc-inner-scroll">
        <div class="flex-1 overflow-y-auto divide-y divide-gray-200 bg-white h-full" id="queue-list" role="region" aria-label="Daftar Antrean Tiket">${listHtml}</div>
      </div>
    </div>
  `;
}

if (typeof window !== "undefined") {
  window.renderHeaderRibbon = renderHeaderRibbon;
  window.renderLevelFilterOptions = renderLevelFilterOptions;
  window.renderQueueFilters = renderQueueFilters;
  window.renderQueueCountBox = renderQueueCountBox;
  window.renderQueueColumn = renderQueueColumn;
}
