/** CAD Command Center Log Activity Formatter & Floating White Table Renderer. */
const _AUDIT_MONTHS = [
  "Januari", "Februari", "Maret", "April", "Mei", "Juni",
  "Juli", "Agustus", "September", "Oktober", "November", "Desember",
];

function _resolveAuditFormatter() {
  if (typeof globalThis !== "undefined" && globalThis.CadAuditFormatter) return globalThis.CadAuditFormatter;
  if (typeof require === "function") {
    try { return require("./audit/cad_audit_formatter.js"); } catch (_) { return null; }
  }
  return null;
}

function formatAuditActor(actor, log = null) {
  const devId = String(log?.device_id || log?.detail?._device_id || "").trim();
  if (/^AD[0-9A-Z]{6,}$/i.test(devId)) return devId.toUpperCase();
  const raw = String(actor || "").trim();
  if (/^AD[0-9A-F]{6,}$/i.test(raw)) return raw.toUpperCase();
  const a = raw.toUpperCase();
  if (a === "SISTEM" || a === "SYSTEM" || a.startsWith("SYSTEM:") || a.startsWith("DBSCAN")) return "System";
  if (a === "PELAPOR" || a.startsWith("REPORTER:")) return "Pelapor";
  if (a === "OPERATOR" || a.startsWith("ADMIN:") || a.startsWith("USR_ADM") || a.startsWith("COORDINATOR:")) return "Operator";
  if (a.startsWith("USR_")) return raw;
  return "User";
}

function _parseAuditIso(raw) {
  const s = String(raw || "").trim();
  if (!s) return NaN;
  const iso = /^\d{4}-\d{2}-\d{2} /.test(s) ? s.replace(" ", "T") : s;
  return Date.parse(!/(?:Z|[+-]\d{2}:?\d{2})$/i.test(iso) && /^\d{4}-\d{2}-\d{2}T/.test(iso) ? `${iso}Z` : iso);
}

function _getAuditDateFilter() {
  const f = typeof CommensysTopology !== "undefined" ? CommensysTopology?.state?.auditFilters : null;
  return {
    year: String(f?.year || "").trim(),
    month: String(f?.month || "").trim(),
    day: String(f?.day || "").trim(),
  };
}

function _formatAuditTimeHtml(log, dateFilter, escFn) {
  const rawIso = log?.at || log?.timestamp || "";
  const ms = _parseAuditIso(rawIso);
  if (Number.isFinite(ms)) {
    const d = new Date(ms);
    const p2 = (n) => String(n).padStart(2, "0");
    const hms = `${p2(d.getHours())}:${p2(d.getMinutes())}:${p2(d.getSeconds())}`;
    const timeHtml = `<span style="color:#DC2626">${escFn(hms)}</span>`;
    if (dateFilter?.day) return timeHtml;
    const mon = (_AUDIT_MONTHS[d.getMonth()] || "").slice(0, 3);
    const dayLabel = escFn(`${mon} ${d.getDate()}`);
    return `<strong style="font-weight:700;color:#111827">${dayLabel}</strong>, ${d.getFullYear()} ${timeHtml}`;
  }
  const fallback = log?.time ? String(log.time) : "--";
  return dateFilter?.day ? `<span style="color:#DC2626">${escFn(fallback)}</span>` : escFn(fallback);
}

function formatAuditDetails(log) {
  const fmt = _resolveAuditFormatter();
  if (fmt?.formatAuditDetails) return fmt.formatAuditDetails(log);
  return String(log?.details || log?.action || "Aktivitas sistem");
}

function formatAuditDetailsHtml(log, escFn) {
  const esc = typeof escFn === "function" ? escFn : (v) => String(v ?? "");
  const fmt = _resolveAuditFormatter();
  if (fmt?.formatAuditDetailsHtml) return fmt.formatAuditDetailsHtml(log, esc);
  return esc(formatAuditDetails(log));
}

function renderAuditTrail(logs) {
  const escFn = typeof escapeHtml === "function" ? escapeHtml : (v) => String(v ?? "");
  const dateFilter = _getAuditDateFilter();
  const filteredLogs = dateFilter.year
    ? (typeof CommensysTopology !== "undefined" && typeof CommensysTopology.filterLocalAuditLogs === "function"
      ? CommensysTopology.filterLocalAuditLogs(logs)
      : logs)
    : [];
  const explorerHtml = typeof renderAuditExplorerControls === "function" ? renderAuditExplorerControls() : "";
  const dateSelectsHtml = typeof renderAuditDateSelects === "function"
    ? renderAuditDateSelects()
    : (typeof CommensysTopology !== "undefined" && typeof CommensysTopology.renderAuditDateSelects === "function" ? CommensysTopology.renderAuditDateSelects() : "");
  const emptyPrompt = !dateFilter.year
    ? "Specify the time, minimum requirement is year"
    : "Tidak ada aktivitas pada periode yang dipilih.";
  const rowsHtml = filteredLogs.length
    ? filteredLogs.map((log) => `
      <tr class="cad-audit-row bg-white hover:bg-gray-50 transition-colors">
        <td class="px-2.5 py-2 font-['Arial',sans-serif] font-normal text-xs text-gray-900 whitespace-nowrap" style="font-family: Arial, sans-serif;">${_formatAuditTimeHtml(log, dateFilter, escFn)}</td>
        <td class="px-2.5 py-2 font-['Arial',sans-serif] font-normal text-xs text-gray-900 whitespace-nowrap" style="font-family: Arial, sans-serif;">${escFn(formatAuditActor(log.actor, log))}</td>
        <td class="px-2.5 py-2 font-['Arial',sans-serif] font-normal text-xs text-[#111827] leading-snug break-words" style="font-family: Arial, sans-serif;"><div class="cad-audit-desc">${formatAuditDetailsHtml(log, escFn)}</div></td>
      </tr>
    `).join("")
    : `<tr class="bg-white"><td colspan="3" class="px-4 py-12 text-center font-['Arial',sans-serif] font-normal text-xs text-[#6B7280]" style="font-family: Arial, sans-serif; color: #6B7280;">${escFn(emptyPrompt)}</td></tr>`;
  const auditOpen = (typeof window !== "undefined" && window.CadMotion?.initialOpenAttr?.("audit", true)) || "true";
  return `
    <div class="space-y-2 pt-3 border-t border-gray-200">
      <div class="cad-strip-black cad-navy-surface text-white px-3.5 py-1.5 rounded-md flex items-center justify-between gap-2"><h4 class="font-['Plus_Jakarta_Sans',sans-serif] font-bold text-white text-sm tracking-tight text-left shrink-0">Log Activity</h4>${dateSelectsHtml}</div>
      ${explorerHtml}
      <div id="cad-audit-acc" class="cad-acc" data-acc-key="audit" data-open="${auditOpen}">
        <div class="cad-acc-inner">
          <div class="cad-audit-scroll-bounds overflow-x-auto bg-white" tabindex="0" role="region" aria-label="Tabel Log Activity">
            <table class="cad-audit-table w-full text-xs font-['Arial',sans-serif] bg-white">
              <caption class="sr-only">Log Activity Commensys Admin CAD</caption>
              <thead class="cad-navy-surface text-white">
                <tr class="cad-navy-surface text-white border-b cad-navy-border">
                  <th scope="col" class="px-3 py-2 text-left font-['Inter',sans-serif] font-bold text-white whitespace-nowrap">Waktu</th>
                  <th scope="col" class="px-3 py-2 text-left font-['Inter',sans-serif] font-bold text-white whitespace-nowrap">ID</th>
                  <th scope="col" class="px-3 py-2 text-left font-['Inter',sans-serif] font-bold text-white">Keterangan</th>
                </tr>
              </thead>
              <tbody class="cad-audit-tbody bg-white">${rowsHtml}</tbody>
            </table>
          </div>
        </div>
      </div>
    </div>
  `;
}

if (typeof window !== "undefined") {
  window.formatAuditActor = formatAuditActor;
  window.formatAuditDetails = formatAuditDetails;
  window.formatAuditDetailsHtml = formatAuditDetailsHtml;
  window.renderAuditTrail = renderAuditTrail;
}
if (typeof module !== "undefined" && module.exports) {
  module.exports = { formatAuditActor, formatAuditDetails, formatAuditDetailsHtml, renderAuditTrail };
}
