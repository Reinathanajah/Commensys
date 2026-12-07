/** Admin CAD Direct Message Section Renderer (Inactive Dimmed Gate, Header "To :" & 0/500 Send Triangle). */
(function (root) {
  const MAX_DIRECT_MESSAGE_LEN = 500;
  const MAX_DM_NAME_LEN = 16;
  const _esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));

  function formatDirectMessageRecipientName(raw, maxLen = MAX_DM_NAME_LEN) {
    const clean = String(raw || "").split("·")[0].trim() || "Pengguna";
    if (clean.length <= maxLen) return clean;
    return `${clean.slice(0, Math.max(1, maxLen - 3)).trimEnd()}...`;
  }

  function _normalizeTarget(raw) {
    if (!raw || typeof raw !== "object") return null;
    const uid = String(raw.userId || raw.user_id || raw.id || "").trim();
    if (!uid || uid === "-") return null;
    const fullName = String(raw.displayName || raw.display_name || raw.username || uid).trim() || "Pengguna";
    return { userId: uid, displayName: fullName };
  }

  function renderDirectMessageSection(opts = {}) {
    const rawTarget = opts.target !== undefined ? opts.target : root.adminDirectMessageTarget;
    const target = _normalizeTarget(rawTarget);
    const isActive = Boolean(target);
    const rawDraft = opts.draft !== undefined ? String(opts.draft) : String(root.adminDirectMessageDraft || "");
    const draft = isActive
      ? (rawDraft.length > MAX_DIRECT_MESSAGE_LEN ? rawDraft.slice(0, MAX_DIRECT_MESSAGE_LEN) : rawDraft)
      : "";
    const sending = Boolean(opts.sending ?? root.adminDirectMessageSending);
    const trimmedLen = draft.trim().length;
    const charCount = draft.length;
    const canSend = isActive && !sending && trimmedLen > 0 && charCount <= MAX_DIRECT_MESSAGE_LEN;
    const dimBtnCls = canSend ? "" : "is-dimmed";
    const disBtnAttr = canSend ? "" : ' disabled aria-disabled="true"';
    const disInputAttr = isActive ? "" : ' disabled aria-disabled="true" tabindex="-1"';
    const countCls = charCount >= MAX_DIRECT_MESSAGE_LEN ? "cad-stat-red text-[#dc2626]" : "text-gray-500";
    const shortName = target ? formatDirectMessageRecipientName(target.displayName) : "";
    const toHeaderHtml = isActive
      ? `<span id="cad-dm-recipient-label" class="cad-dm-header-to" title="To : ${_esc(target.displayName)}">To : ${_esc(shortName)}</span>`
      : "";
    const sendTip = !isActive
      ? "Pilih ikon Chat pada Account Box untuk mengaktifkan Direct Message"
      : (trimmedLen > 0 ? `Kirim Direct Message ke ${target.displayName}` : "Tuliskan pesan terlebih dahulu");
    const triSvg = `<svg class="w-5 h-5" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M2.01 21L23 12 2.01 3 2 10l15 2-15 2z"/></svg>`;
    const stateCls = isActive ? "is-active" : "is-inactive";

    return `
      <div class="space-y-2 pt-3 border-t border-gray-200 cad-dm-section ${stateCls}" id="cad-direct-message-section" data-active="${isActive ? "true" : "false"}" data-target-user-id="${_esc(target?.userId || "")}">
        <div class="cad-strip-black cad-navy-surface text-white px-3.5 py-1.5 rounded-md flex items-center justify-between gap-2">
          <h4 class="font-['Plus_Jakarta_Sans',sans-serif] font-bold text-white text-sm tracking-tight text-left shrink-0">Direct Message</h4>
          ${toHeaderHtml}
        </div>
        <div class="cad-broadcast-box cad-dm-box space-y-2">
          <textarea id="input-admin-direct-message" maxlength="${MAX_DIRECT_MESSAGE_LEN}" rows="3" class="w-full p-2 border border-gray-300 rounded text-xs bg-white text-gray-900 resize-none focus:outline-none focus:border-blue-500 font-['Plus_Jakarta_Sans',sans-serif]" placeholder="Tuliskan pesan langsung ke widget pengguna..."${disInputAttr}>${_esc(draft)}</textarea>
          <div class="flex items-center justify-between pt-0.5">
            <span id="cad-dm-char-count" class="text-[11px] font-normal tabular-nums ${countCls}">${charCount}/${MAX_DIRECT_MESSAGE_LEN}</span>
            <button type="button" id="btn-send-admin-direct-message" class="cad-broadcast-send-btn ${dimBtnCls}" title="${_esc(sendTip)}" aria-label="Kirim Direct Message"${disBtnAttr}>${triSvg}</button>
          </div>
        </div>
      </div>`;
  }

  const api = {
    MAX_DIRECT_MESSAGE_LEN,
    MAX_DM_NAME_LEN,
    formatDirectMessageRecipientName,
    renderDirectMessageSection,
  };
  root.CadDirectMessageView = api;
  root.renderDirectMessageSection = renderDirectMessageSection;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

