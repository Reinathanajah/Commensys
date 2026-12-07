/** Escaped UI Renderer for Reported Accounts Moderation Queue (< 60 LOC). */
(function (root) {
  function esc(val) {
    return typeof root.escapeHtml === "function" ? root.escapeHtml(val) : String(val ?? "");
  }

  function _partyCardApi() {
    if (root.CadModerationPartyCard) return root.CadModerationPartyCard;
    return typeof require === "function" ? require("./moderation_party_card.js") : null;
  }

  function renderReporterResponseBox(item) {
    const sel = root.__cadModRecipientState?.get?.(item.reportId) || null;
    const dm = root.__cadModDraftState;
    const draft = dm?.has?.(item.reportId) ? dm.get(item.reportId) : null;
    return _partyCardApi()?.renderSeparateResponseBox?.(item, sel, draft) || "";
  }

  function renderReportedAccountCard(item, isExpanded) {
    const api = _partyCardApi();
    const bg = isExpanded ? "cad-navy-surface text-white" : "bg-white hover:bg-gray-50";
    const idCls = isExpanded ? "text-white" : "text-gray-900";
    const boxIcon = typeof root.iconSvg === "function"
      ? root.iconSvg(isExpanded ? "CardBoxWhite" : "CardBoxNavy", "w-4 h-4")
      : "Arsip";
    const delMap = root.__cadModPartyDeleteState;
    const repDel = delMap?.get?.(`${item.reportId}:reported`) || null;
    const rprDel = delMap?.get?.(`${item.reportId}:reporter`) || null;
    const openAttr = root.CadMotion?.initialOpenAttr?.(`report:${item.reportId}`, isExpanded) || "true";
    const body = isExpanded && api
      ? `<div class="cad-acc" data-acc-key="report:${esc(item.reportId)}" data-open="${openAttr}"><div class="cad-acc-inner"><div class="border-t cad-navy-border bg-white">${api.renderPartyProfileSection("Reported", item.reportedUser || {}, item.reportId, "reported", repDel)}${api.renderPartyProfileSection("Reporter", item.reporterUser || {}, item.reportId, "reporter", rprDel)}${renderReporterResponseBox(item)}</div></div></div>`
      : "";
    return `
      <div data-id="${esc(item.reportId)}" class="account-card border cad-navy-border rounded overflow-hidden bg-white shadow-xs">
        <div data-toggle-account-id="${esc(item.reportId)}" class="account-toggle-header flex items-center justify-between px-3.5 py-2 cursor-pointer select-none ${bg}">
          <span class="font-bold text-xs ${idCls} tracking-wider">${esc(item.reportId)}</span>
          <button type="button" class="btn-archive-report-card p-1 bg-transparent border-0 rounded cursor-pointer transition-transform active:scale-95 shrink-0" title="Sembunyikan dari tampilan (data tetap tersimpan)" aria-label="Sembunyikan kartu ${esc(item.reportId)}" data-id="${esc(item.reportId)}">${boxIcon}</button>
        </div>
        ${body}
      </div>`;
  }

  const api = { renderReporterResponseBox, renderReportedAccountCard };
  root.AccountModerationView = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);
