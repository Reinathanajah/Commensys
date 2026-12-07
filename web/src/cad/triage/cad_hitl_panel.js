/**
 * Renders Laya HITL status badges, volunteer Offer dispatch controls, and resolve/split actions.
 */
(function (root) {
  function _esc(v) {
    const fn = root.escapeHtml || root.CommensysSanitize?.escapeHtml;
    if (typeof fn === "function") return fn(v);
    return String(v ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;");
  }

  function getTriageStatusBadge(inc) {
    const status = String(inc?.triageStatus || "pending").toLowerCase();
    if (status === "pending") {
      return `<span data-hitl-state="pending" class="cad-badge-pending text-[10px] font-bold text-white px-2 py-0.5 rounded border select-none">MENUNGGU ANALISIS LAYA (HITL)</span>`;
    }
    if (status === "fallback") {
      return `<span data-hitl-state="fallback" class="cad-badge-fallback text-[10px] font-bold text-white px-2 py-0.5 rounded border select-none">FALLBACK HEURISTIK LOKAL</span>`;
    }
    if (status === "reviewed") {
      return `<span data-hitl-state="reviewed" class="cad-badge-dark-pill text-[10px] font-bold text-white cad-navy-surface px-2 py-0.5 rounded border border-white/30 select-none">DIKOREKSI HUMAN (VERIFIED)</span>`;
    }
    return `<span data-hitl-state="completed" class="cad-badge-dark-pill text-[10px] font-bold text-white cad-navy-surface px-2 py-0.5 rounded border border-white/30 select-none">LAYA PRIVATE · SIAP OFFER</span>`;
  }

  function _volunteerOptionsHtml(offeredTo) {
    const roster = Array.isArray(root.__cadVolunteers) && root.__cadVolunteers.length
      ? root.__cadVolunteers.map((v) => ({ id: v.username || v.id, label: `${v.display_name || v.username} (${v.is_online ? "Online" : "Siaga"})` }))
      : [
          { id: "ahmad-relawan", label: "ahmad-relawan (Relawan Aktif UI)" },
          { id: "volunteer-1", label: "volunteer-1 (Unit Siaga)" },
        ];
    return roster.map((v) => `<option value="${_esc(v.id)}" ${offeredTo === v.id ? "selected" : ""}>${_esc(v.label)}</option>`).join("");
  }

  function renderHitlDispatchControls(inc) {
    const status = String(inc?.triageStatus || "").toLowerCase();
    const isPending = status === "pending";
    const isResolved = inc?.status === "resolved" || inc?.status === "cancelled" || inc?.status === "closed";
    const offeredTo = inc?.offeredTo || inc?.acceptedBy || "";
    const offeredList = Array.isArray(inc?.offeredToList) ? inc.offeredToList : (offeredTo ? [offeredTo] : []);
    const acceptedList = Array.isArray(inc?.acceptedVolunteerIds) ? inc.acceptedVolunteerIds : (inc?.acceptedBy ? [inc.acceptedBy] : []);
    const statusBanner = isPending
      ? `<p class="text-[11px] font-semibold text-amber-800 bg-amber-50 border border-amber-200 rounded px-2.5 py-1.5">Menunggu analisis Laya atau koreksi manual operator sebelum Offer dikunci-lepas.</p>`
      : "";
    const rosterSummary = offeredList.length || acceptedList.length
      ? `<div class="text-[11px] text-gray-700 bg-slate-50 border border-slate-200 rounded px-2.5 py-1">Ditawarkan: <span class="font-semibold">${offeredList.length}</span> · Diterima: <span class="font-semibold text-emerald-700">${acceptedList.length}</span></div>`
      : "";

    return `
      <div class="space-y-2.5 pt-2 border-t border-gray-200" id="cad-hitl-dispatch-box">
        <div class="cad-strip-black cad-navy-surface text-white px-3.5 py-1.5 rounded-md flex items-center justify-between gap-2">
          <h4 class="font-['Plus_Jakarta_Sans',sans-serif] font-bold text-white text-sm tracking-tight">Penugasan &amp; HITL</h4>
          ${getTriageStatusBadge(inc)}
        </div>
        ${statusBanner}${rosterSummary}
        <div class="flex flex-wrap items-center gap-2">
          <select id="select-offer-volunteer" data-id="${inc.id}" class="flex-1 min-w-[140px] bg-white border border-gray-300 rounded-lg px-2.5 py-2 text-xs text-gray-800 font-medium focus:outline-none focus:border-blue-500">
            ${_volunteerOptionsHtml(offeredTo)}
          </select>
          <button id="btn-admin-offer" data-id="${inc.id}" type="button" ${isResolved ? "disabled" : ""} title="${isPending ? "HITL aktif: klik menguji guard 409 atau koreksi triase dulu" : "Kirim penawaran tugas resmi ke relawan"}" class="px-3.5 py-2 ${isPending ? "bg-amber-600 hover:bg-amber-700" : "bg-emerald-700 hover:bg-emerald-800"} disabled:opacity-50 text-white font-bold text-xs rounded-lg shadow-xs transition-colors cursor-pointer">
            Tugaskan Relawan
          </button>
        </div>
        <div class="flex flex-wrap items-center justify-end gap-2 pt-1">
          ${(status === "pending" || status === "fallback") ? `<button id="btn-retry-laya" data-id="${inc.id}" type="button" class="px-3 py-1.5 bg-amber-100 hover:bg-amber-200 text-amber-900 border border-amber-300 font-semibold text-xs rounded-lg cursor-pointer">Uji Laya Ulang</button>` : ""}
          ${inc?.clusterId ? `<button id="btn-separate-cluster" data-id="${inc.id}" type="button" class="px-3 py-1.5 bg-white hover:bg-gray-50 text-gray-800 border border-gray-300 font-semibold text-xs rounded-lg cursor-pointer">Pisahkan Klaster</button>` : ""}
          ${!isResolved ? `<button id="btn-admin-resolve" data-id="${inc.id}" type="button" class="cad-btn-navy px-3.5 py-2 text-white font-bold text-xs rounded-lg shadow-xs cursor-pointer">Selesaikan</button>` : ""}
          <button id="btn-admin-purge" data-id="${inc.id}" type="button" class="px-3.5 py-2 bg-red-700 hover:bg-red-800 text-white font-bold text-xs rounded-lg shadow-xs cursor-pointer">Purge Event</button>
          <button id="btn-open-triage" type="button" class="px-4 py-2 bg-[#0284c7] hover:bg-[#0369a1] text-white font-bold text-xs rounded-lg shadow-xs cursor-pointer">Koreksi Triase Manual</button>
        </div>
      </div>
    `;
  }

  const exportsObj = { getTriageStatusBadge, renderHitlDispatchControls };
  root.CadHitlPanel = exportsObj;
  root.renderHitlDispatchControls = renderHitlDispatchControls;
  root.getTriageStatusBadge = getTriageStatusBadge;
  if (typeof module !== "undefined" && module.exports) module.exports = exportsObj;
})(typeof globalThis !== "undefined" ? globalThis : window);
