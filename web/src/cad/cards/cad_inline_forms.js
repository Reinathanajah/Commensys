/** CAD Incident Card Inline Forms (Level, Status, Purge Event & DBSCAN Cluster Toggle). */
function _cadInlineEsc(value) {
  return typeof escapeHtml === "function" ? escapeHtml(value) : String(value ?? "");
}

function renderInlineLevelForm(inc, levelLabel) {
  const safeId = _cadInlineEsc(inc.id);
  const accOpen = (typeof window !== "undefined" && window.CadMotion?.initialOpenAttr?.(`inline:level:${inc.id}`, true)) || "true";
  return `
    <tr class="bg-white border-b border-gray-300">
      <td colspan="2" class="p-0 bg-white border-t border-gray-100 shadow-xs font-['Inter',-apple-system,BlinkMacSystemFont,'Segoe_UI',sans-serif]">
        <div class="cad-acc" data-acc-key="inline:level:${safeId}" data-open="${accOpen}"><div class="cad-acc-inner p-3">
        <form class="form-save-level space-y-2.5" data-id="${safeId}">
          <div class="flex items-center justify-between gap-2">
            <label for="lvl-select-${safeId}" class="font-bold text-gray-900 text-xs whitespace-nowrap">Koreksi Level</label>
            <select id="lvl-select-${safeId}" name="urgency" class="input-new-level bg-white border border-gray-300 rounded px-2.5 py-1 text-xs text-gray-800 font-medium focus:outline-none focus:border-blue-500 cursor-pointer flex-1 max-w-[140px]">
              <option value="Emergency" ${levelLabel === "Emergency" ? "selected" : ""}>Emergency</option>
              <option value="Urgent" ${levelLabel === "Urgent" ? "selected" : ""}>Urgent</option>
              <option value="Moderate" ${levelLabel === "Moderate" ? "selected" : ""}>Moderate</option>
              <option value="Normal" ${levelLabel === "Normal" ? "selected" : ""}>Normal</option>
            </select>
          </div>
          <div class="border-t cad-navy-border my-2"></div>
          <div class="space-y-1">
            <label for="lvl-reason-${safeId}" class="block font-bold text-gray-900 text-xs">Alasan Merubah</label>
            <textarea id="lvl-reason-${safeId}" name="reason" required class="input-level-reason w-full p-2 border border-gray-300 rounded text-xs bg-white text-gray-800 placeholder-gray-400 focus:outline-none focus:border-blue-500 leading-snug resize-y font-['Inter',sans-serif]" rows="2" placeholder="Tuliskan alasan perubahan triase..."></textarea>
          </div>
          <div class="flex items-center justify-end gap-3 pt-1">
            <button type="button" class="btn-cancel-edit-level p-1 text-gray-900 hover:text-red-600 transition-colors cursor-pointer" title="Batal" data-id="${safeId}">${iconSvg("X", "w-4 h-4 stroke-[1.5]")}</button>
            <button type="submit" class="btn-submit-edit-level p-1 text-gray-900 hover:text-emerald-600 transition-colors cursor-pointer" title="Simpan" data-id="${safeId}">${iconSvg("Check", "w-4 h-4 stroke-[1.5]")}</button>
          </div>
        </form>
        </div></div>
      </td>
    </tr>
  `;
}

function renderInlineStatusForm(inc, statusMeta) {
  const safeId = _cadInlineEsc(inc.id);
  const statuses = ["Acknowledged", "Broadcasting", "Offered", "Accepted", "Finished", "Cancelled"];
  const opts = statuses.map((s) => `<option value="${s}" ${statusMeta.label === s ? "selected" : ""}>${s}</option>`).join("");
  const accOpen = (typeof window !== "undefined" && window.CadMotion?.initialOpenAttr?.(`inline:status:${inc.id}`, true)) || "true";
  return `
    <tr class="bg-white border-t border-gray-300">
      <td colspan="2" class="p-0 bg-white shadow-xs font-['Inter',-apple-system,BlinkMacSystemFont,'Segoe_UI',sans-serif]">
        <div class="cad-acc" data-acc-key="inline:status:${safeId}" data-open="${accOpen}"><div class="cad-acc-inner p-3">
        <form class="form-save-status space-y-2.5" data-id="${safeId}">
          <div class="flex items-center justify-between gap-2">
            <label for="status-select-${safeId}" class="font-bold text-gray-900 text-xs whitespace-nowrap">Ubah Status</label>
            <select id="status-select-${safeId}" name="status" class="input-new-status bg-white border border-gray-300 rounded px-2.5 py-1 text-xs text-gray-800 font-medium focus:outline-none focus:border-blue-500 cursor-pointer flex-1 max-w-[140px]">${opts}</select>
          </div>
          <div class="border-t cad-navy-border my-2"></div>
          <div class="space-y-1">
            <label for="status-reason-${safeId}" class="block font-bold text-gray-900 text-xs">Alasan Merubah</label>
            <textarea id="status-reason-${safeId}" name="reason" required class="input-status-reason w-full p-2 border border-gray-300 rounded text-xs bg-white text-gray-800 placeholder-gray-400 focus:outline-none focus:border-blue-500 leading-snug resize-y font-['Inter',sans-serif]" rows="2" placeholder="Tuliskan alasan perubahan status event..."></textarea>
          </div>
          <div class="flex items-center justify-end gap-3 pt-1">
            <button type="button" class="btn-cancel-edit-status p-1 text-gray-900 hover:text-red-600 transition-colors cursor-pointer" title="Batal" data-id="${safeId}">${iconSvg("X", "w-4 h-4 stroke-[1.5]")}</button>
            <button type="submit" class="btn-submit-edit-status p-1 text-gray-900 hover:text-emerald-600 transition-colors cursor-pointer" title="Simpan" data-id="${safeId}">${iconSvg("Check", "w-4 h-4 stroke-[1.5]")}</button>
          </div>
        </form>
        </div></div>
      </td>
    </tr>
  `;
}

function renderInlinePurgeRow(inc, _isEditingPurge) {
  const safeId = _cadInlineEsc(inc.id);
  const trashIcon = iconSvg("Trash2FilledRed", "w-4 h-4");
  return `
    <tr class="bg-white text-gray-900 border-t border-gray-300">
      <td class="w-24 px-3 py-1.5 font-bold text-gray-900 whitespace-nowrap">Purge Event</td>
      <td class="px-2 py-1.5">
        <div class="flex items-center justify-start">
          <button type="button" class="btn-toggle-purge-event cad-btn-purge-trash p-1 text-red-600 hover:text-red-700 cursor-pointer transition-transform active:scale-95 inline-flex items-center justify-center rounded" title="Purge Event" aria-label="Purge Event" data-id="${safeId}">${trashIcon}</button>
        </div>
      </td>
    </tr>
  `;
}

function getDbscanExplanation(inc, allIncidents) {
  if (typeof window !== "undefined" && window.DbscanClusterView) return window.DbscanClusterView.getDbscanExplanation(inc, allIncidents);
  return inc?.clusterId ? `Klaster #${_cadInlineEsc(inc.clusterId)}` : "";
}

function renderInlineDbscanDropdown(inc, allIncidents) {
  if (typeof window !== "undefined" && window.DbscanClusterView) return window.DbscanClusterView.renderInlineDbscanDropdown(inc, allIncidents);
  return "";
}

if (typeof window !== "undefined") {
  Object.assign(window, { renderInlineLevelForm, renderInlineStatusForm, renderInlinePurgeRow, getDbscanExplanation, renderInlineDbscanDropdown });
}
