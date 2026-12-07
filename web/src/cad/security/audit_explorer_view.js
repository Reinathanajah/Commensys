/** Pencarian, Filter Tanggal (01 Nov 2026..HARI H), & Ekspor Aman CSV/JSON Log Activity CAD. */
(function (root) {
  const _MONTHS = ["Januari", "Februari", "Maret", "April", "Mei", "Juni", "Juli", "Agustus", "September", "Oktober", "November", "Desember"];
  const _MIN_YEAR = 2026, _MIN_MONTH_2026 = 11;
  const esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));
  const _p2 = (n) => String(n).padStart(2, "0");

  function _resolveHariH(state) {
    const raw = typeof state?.nowProvider === "function" ? state.nowProvider() : new Date();
    const d = raw instanceof Date && Number.isFinite(raw.getTime()) ? raw : new Date();
    const minD = new Date(2026, 10, 1, 23, 59, 59, 999);
    return d.getTime() < minD.getTime() ? minD : d;
  }
  function _parseValidRangeInt(raw, min, max) {
    if (!raw) return null;
    const num = Number(raw);
    return Number.isInteger(num) && num >= min && num <= max ? num : null;
  }

  function normalizeAuditDateFilters(state) {
    const f = (state.auditFilters = state.auditFilters || { q: "", actor: "ALL", source: "all", limit: 30, year: "", month: "", day: "" });
    const now = _resolveHariH(state), maxY = now.getFullYear(), maxMNow = now.getMonth() + 1, maxDNow = now.getDate();
    const yNum = _parseValidRangeInt(f.year, _MIN_YEAR, maxY);
    if (yNum === null) {
      f.year = ""; f.month = ""; f.day = "";
      return { f, now, maxY, minM: _MIN_MONTH_2026, maxM: maxMNow, maxD: maxDNow };
    }
    const minM = yNum === _MIN_YEAR ? _MIN_MONTH_2026 : 1, maxM = yNum === maxY ? maxMNow : 12;
    const mNum = _parseValidRangeInt(f.month, minM, maxM);
    if (mNum === null) {
      f.month = ""; f.day = ""; f.year = String(yNum);
      return { f, now, maxY, minM, maxM, maxD: 31 };
    }
    const daysInM = new Date(yNum, mNum, 0).getDate();
    const maxD = (yNum === maxY && mNum === maxMNow) ? Math.min(maxDNow, daysInM) : daysInM;
    const dNum = _parseValidRangeInt(f.day, 1, maxD);
    f.day = dNum === null ? "" : _p2(dNum);
    f.month = _p2(mNum); f.year = String(yNum);
    return { f, now, maxY, minM, maxM, maxD };
  }
  function renderAuditDateSelects(state) {
    const { f, maxY, minM, maxM, maxD } = normalizeAuditDateFilters(state || {});
    const yOpts = ['<option value="">Tahun</option>'];
    for (let y = _MIN_YEAR; y <= maxY; y += 1) yOpts.push(`<option value="${y}" ${f.year === String(y) ? "selected" : ""}>${y}</option>`);
    const mOpts = ['<option value="">Bulan</option>'];
    if (f.year) for (let m = minM; m <= maxM; m += 1) { const mv = _p2(m); mOpts.push(`<option value="${mv}" ${f.month === mv ? "selected" : ""}>${_MONTHS[m - 1]}</option>`); }
    const dOpts = ['<option value="">Tanggal</option>'];
    if (f.year && f.month) for (let d = 1; d <= maxD; d += 1) { const dv = _p2(d); dOpts.push(`<option value="${dv}" ${f.day === dv ? "selected" : ""}>${dv}</option>`); }
    const cls = (val) => `cad-audit-date-select${val ? " has-value" : ""}`;
    return `<div id="cad-audit-date-filters" class="flex items-center gap-1.5 shrink-0" role="group" aria-label="Filter Tanggal Log Activity"><select id="select-audit-day" aria-label="Pilih Tanggal Audit" class="${cls(f.day)}" ${!f.year || !f.month ? "disabled" : ""}>${dOpts.join("")}</select><select id="select-audit-month" aria-label="Pilih Bulan Audit" class="${cls(f.month)}" ${!f.year ? "disabled" : ""}>${mOpts.join("")}</select><select id="select-audit-year" aria-label="Pilih Tahun Audit" class="${cls(f.year)}">${yOpts.join("")}</select></div>`;
  }
  function renderAuditExplorerControls(state) {
    const f = state?.auditFilters || { q: "" };
    return `<div id="cad-audit-explorer-controls" class="cad-log-toolbar flex items-center gap-1.5"><label for="input-audit-search" class="sr-only">Cari aktivitas</label><input id="input-audit-search" type="text" value="${esc(f.q)}" placeholder="Ketik kata kunci aktivitas..." class="cad-log-search flex-1 min-w-0 bg-white border border-gray-300 rounded text-xs text-gray-900" /><button id="btn-audit-export-csv" type="button" class="cad-log-export-btn shrink-0 rounded bg-white border border-gray-300 text-gray-900 text-xs font-semibold cursor-pointer whitespace-nowrap">Export CSV</button><button id="btn-audit-export-json" type="button" class="cad-log-export-btn shrink-0 rounded bg-white border border-gray-300 text-gray-900 text-xs font-semibold cursor-pointer whitespace-nowrap">Export JSON</button></div>`;
  }
  function _resolveDateBounds(state) {
    const { f, now, minM, maxM, maxD } = normalizeAuditDateFilters(state);
    if (!f.year) return null;
    const y = Number(f.year), m1 = f.month ? Number(f.month) : minM, m2 = f.month ? Number(f.month) : maxM;
    const d1 = f.day ? Number(f.day) : 1, d2 = f.day ? Number(f.day) : (f.month ? maxD : new Date(y, m2, 0).getDate());
    const start = new Date(y, m1 - 1, d1, 0, 0, 0, 0), endRaw = new Date(y, m2 - 1, d2, 23, 59, 59, 999);
    const end = endRaw.getTime() > now.getTime() ? now : endRaw;
    return { y, m: f.month ? Number(f.month) : null, d: f.day ? Number(f.day) : null, sinceIso: start.toISOString(), untilIso: end.toISOString() };
  }

  function _matchesAuditDateBounds(log, bounds) {
    if (!bounds) return true;
    const rawTs = String(log.at || log.timestamp || "").trim();
    if (!rawTs) return false;
    const needsUtc = !/(?:Z|[+-]\d{2}:?\d{2})$/i.test(rawTs) && /^\d{4}-\d{2}-\d{2}[T ]/.test(rawTs);
    const ms = Date.parse(needsUtc ? `${rawTs.replace(" ", "T")}Z` : rawTs);
    if (!Number.isFinite(ms)) return false;
    const dt = new Date(ms);
    if (dt.getFullYear() !== bounds.y) return false;
    if (bounds.m !== null && dt.getMonth() + 1 !== bounds.m) return false;
    return bounds.d === null || dt.getDate() === bounds.d;
  }

  function _matchesAuditQuery(log, q) {
    if (!q) return true;
    const detailTxt = typeof log.detail === "object" && log.detail ? JSON.stringify(log.detail) : "";
    const fields = [log.device_id, log.actor, log.action, log.details, detailTxt, log.ticket_id, log.incident_id, log.time, log.at];
    return fields.map((v) => v || "").join(" ").toLowerCase().includes(q);
  }

  function filterLocalAuditLogs(state, logs) {
    const bounds = _resolveDateBounds(state), q = (state.auditFilters.q || "").trim().toLowerCase();
    const actor = state.auditFilters.actor || "ALL", source = state.auditFilters.source || "all";
    const items = state.auditResult && Array.isArray(state.auditResult.items) ? state.auditResult.items : logs;
    return (items || []).filter((log) => {
      if (actor !== "ALL" && String(log.actor || "").toUpperCase() !== actor) return false;
      if (source !== "all" && String(log.source || "cad").toLowerCase() !== source) return false;
      return _matchesAuditDateBounds(log, bounds) && _matchesAuditQuery(log, q);
    });
  }

  function buildAuditExportFilename(state, format) {
    const { f, now } = normalizeAuditDateFilters(state || {});
    const safeExt = String(format || "").toLowerCase() === "csv" ? "csv" : "json";
    const dd = f.day || _p2(now.getDate()), mm = _MONTHS[(f.month ? Number(f.month) : (now.getMonth() + 1)) - 1] || "November", yyyy = f.year || String(now.getFullYear());
    return `${`Log_Commensys_${dd}_${mm}_${yyyy}`.replace(/[^A-Za-z0-9_-]/g, "_")}.${safeExt}`;
  }

  function _buildAuditParams(state, extra = {}) {
    const params = new URLSearchParams(extra);
    if (state.auditFilters.q) params.set("q", state.auditFilters.q);
    if (state.auditFilters.actor && state.auditFilters.actor !== "ALL") params.set("actor", state.auditFilters.actor);
    if (state.auditFilters.source && state.auditFilters.source !== "all") params.set("source", state.auditFilters.source);
    const bounds = _resolveDateBounds(state);
    if (bounds) { params.set("since", bounds.sinceIso); params.set("until", bounds.untilIso); }
    return params;
  }

  async function queryAuditFromBackend(state) {
    const sec = root.CommensysSecurity;
    if (!sec) return;
    state.lastError = "";
    const params = _buildAuditParams(state, { limit: String(state.auditFilters.limit || 50) });
    try {
      const res = await sec.secureFetch(`/api/audit/query?${params.toString()}`);
      const data = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(data.detail || `HTTP ${res.status}`);
      state.auditResult = data;
    } catch (err) { state.lastError = `Log query error: ${err.message}`; }
    root.__commencysRenderAdmin?.();
  }

  async function exportAudit(state, format) {
    const sec = root.CommensysSecurity;
    if (!sec) return;
    const safeExt = String(format || "").toLowerCase() === "csv" ? "csv" : "json";
    const filename = buildAuditExportFilename(state, safeExt), stem = filename.replace(/\.(csv|json)$/i, "");
    const params = _buildAuditParams(state, { fmt: safeExt, filename: stem });
    try {
      const res = await sec.secureFetch(`/api/audit/export?${params.toString()}`);
      let blob;
      if (res.ok) blob = await res.blob();
      else if (res.status === 401 && typeof Blob !== "undefined" && typeof root.eventBus?.getAuditLogs === "function") {
        const rows = filterLocalAuditLogs(state, root.eventBus.getAuditLogs());
        const csvQ = (v) => `"${String(root.sanitizeCsvCell ? root.sanitizeCsvCell(v ?? "") : (v ?? "")).replace(/"/g, '""')}"`;
        const txt = safeExt === "csv" ? ["seq,at,incident_id,device_id,actor,action,keterangan", ...rows.map((r) => [r.seq || "", r.at || r.time || "", r.incident_id || "", r.device_id || "", r.actor || "", r.action || "", root.formatAuditDetails ? root.formatAuditDetails(r) : (r.action || "")].map(csvQ).join(","))].join("\r\n") : JSON.stringify({ items: rows }, null, 2);
        blob = new Blob([txt], { type: safeExt === "csv" ? "text/csv;charset=utf-8" : "application/json;charset=utf-8" });
      } else throw new Error((await res.json().catch(() => ({}))).detail || `HTTP ${res.status}`);
      if (typeof root.showSaveFilePicker === "function") {
        const mime = safeExt === "csv" ? "text/csv" : "application/json";
        const handle = await root.showSaveFilePicker({ suggestedName: filename, types: [{ description: `Commensys Audit ${safeExt.toUpperCase()}`, accept: { [mime]: [`.${safeExt}`] } }] });
        const writable = await handle.createWritable(); await writable.write(blob); await writable.close();
      } else if (typeof document !== "undefined" && typeof URL !== "undefined" && URL.createObjectURL) {
        const blobUrl = URL.createObjectURL(blob), a = document.createElement("a");
        a.href = blobUrl; a.download = filename; a.rel = "noopener"; a.click();
        setTimeout(() => URL.revokeObjectURL?.(blobUrl), 1000);
      }
      root.showToast?.(`Export ${filename} siap.`, "success");
    } catch (err) {
      if (err?.name === "AbortError") return;
      state.lastError = `Export gagal: ${err.message}`;
      root.showToast?.(state.lastError, "error");
      root.__commencysRenderAdmin?.();
    }
  }

  const auditView = { normalizeAuditDateFilters, renderAuditDateSelects, renderAuditExplorerControls, filterLocalAuditLogs, buildAuditExportFilename, queryAuditFromBackend, exportAudit };
  root.CommensysTopologyParts = { ...(root.CommensysTopologyParts || {}), auditView };
  if (typeof module !== "undefined" && module.exports) module.exports = auditView;
})(typeof globalThis !== "undefined" ? globalThis : window);
