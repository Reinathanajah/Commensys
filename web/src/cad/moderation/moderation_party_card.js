/** Modular Party Profile Section & Separate Reason/Response Box Renderer for Reported Account CAD. */
(function (root) {
  const _esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));

  function _safeAvatar(raw) {
    const s = String(raw || "").trim();
    return (/^data:image\/(png|jpeg|jpg|webp);base64,[A-Za-z0-9+/=]+$/i.test(s) || /^https?:\/\/\S+$/i.test(s)) ? s : "";
  }

  function _formatJoined(iso) {
    const raw = String(iso || "").trim();
    if (!raw || raw === "-") return "-";
    const ms = Date.parse(/^\d{4}-\d{2}-\d{2}$/.test(raw) ? `${raw}T00:00:00Z` : raw);
    if (!Number.isFinite(ms)) return raw.slice(0, 10) || "-";
    const m = ["Januari", "Februari", "Maret", "April", "Mei", "Juni", "Juli", "Agustus", "September", "Oktober", "November", "Desember"];
    const d = new Date(ms);
    return `${d.getUTCDate()} ${m[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
  }

  function _initials(name, fallback = "US") {
    const clean = String(name || fallback).trim();
    const parts = clean.split(/\s+/).filter(Boolean);
    return parts.length >= 2 ? `${parts[0][0]}${parts[1][0]}`.toUpperCase() : clean.slice(0, 2).toUpperCase() || fallback;
  }

  function _avatarInner(party, displayName, small = false) {
    const deleted = Boolean(party?.deleted);
    const src = !deleted ? _safeAvatar(party?.avatarData || party?.avatar_data) : "";
    if (src) return `<img src="${_esc(src)}" alt="${_esc(displayName)}" class="cad-reporter-avatar-img w-full h-full object-cover rounded-full" />`;
    const bg = !deleted && /^#[0-9a-f]{6}$/i.test(String(party?.avatarColor || party?.avatar_color || "")) ? (party.avatarColor || party.avatar_color) : (deleted ? "#94a3b8" : "#1d4ed8");
    const txt = deleted ? "-" : _initials(displayName);
    const fs = small ? "text-[10px]" : "text-xs";
    return `<span class="cad-reporter-avatar-initials w-full h-full rounded-full flex items-center justify-center text-white font-bold ${fs} select-none" style="background-color:${bg};">${_esc(txt)}</span>`;
  }

  function _renderBlurOverlay(reportId, role, party, deleteState) {
    if (deleteState === "deleting") {
      return `<div class="cad-profile-blur-overlay" data-state="deleting" role="status" aria-live="polite"><div class="cad-del-buffer-spinner" aria-hidden="true"></div><span class="mt-2.5 text-xs text-gray-800 font-normal">Menghapus akun...</span></div>`;
    }
    if (deleteState !== "confirm") return "";
    const name = party?.displayName || party?.username || "-";
    return `
      <div class="cad-profile-blur-overlay" data-state="confirm" role="dialog" aria-modal="true">
        <p class="cad-del-prompt-text">Delete user <strong class="cad-del-prompt-name">${_esc(name)}</strong> account?</p>
        <div class="cad-del-actions">
          <button type="button" class="cad-del-choice-yes btn-mod-confirm-delete-user" data-id="${_esc(reportId)}" data-party-role="${_esc(role)}" data-user-id="${_esc(party?.userId || "")}">Yes</button>
          <button type="button" class="cad-del-choice-no btn-mod-cancel-delete-user" data-id="${_esc(reportId)}" data-party-role="${_esc(role)}">No</button>
        </div>
      </div>`;
  }

  function _iconOr(name, cls, fallback) {
    return typeof root.iconSvg === "function" ? root.iconSvg(name, cls) : fallback;
  }

  function _resolvePartyCardView(p) {
    if (p.deleted) {
      return {
        uid: "-", hasUid: false, displayName: "-", joinedText: "-", emailText: "-",
        reqText: "-", volText: "-", statusText: "-", statusCls: "text-gray-700",
        accuRaw: "-", accuCls: "text-gray-700", canDel: false,
      };
    }
    const uid = String(p.userId || "").trim();
    const hasUid = Boolean(uid && uid !== "-");
    const accuRaw = Number(p.reportedAccu ?? p.reportedCount ?? 0);
    return {
      uid,
      hasUid,
      displayName: p.displayName || p.username || "Warga Siaga",
      joinedText: _formatJoined(p.joinedIn),
      emailText: p.email || "-",
      reqText: String(Number(p.requestTicketCount ?? 0)),
      volText: String(Number(p.volunteeringDoneCount ?? 0)),
      statusText: p.isOnline ? "Online" : "Offline",
      statusCls: p.isOnline ? "cad-stat-green text-[#15803d]" : "cad-stat-red text-[#dc2626]",
      accuRaw,
      accuCls: accuRaw > 0 ? "cad-stat-red text-[#dc2626]" : "text-gray-900",
      canDel: Boolean(hasUid && p.canDeleteUser !== false),
    };
  }

  function _renderPartyActions(reportId, partyRole, view) {
    const baseCallDisabled = !view.hasUid;
    const inCall = Boolean(view.hasUid && root.CadVoiceCall?.isUserBeingCalled?.(view.uid));
    const noCallAttr = (baseCallDisabled || inCall) ? ' disabled aria-disabled="true"' : "";
    const dimCls = inCall ? " is-call-active-dimmed" : "";
    const noChatAttr = !view.hasUid ? ' disabled aria-disabled="true"' : "";
    const noDelAttr = !view.canDel ? ' disabled aria-disabled="true"' : "";
    const baseVoiceTitle = view.hasUid ? "Voice Call In-App" : "Akun tidak tersedia";
    const baseVideoTitle = view.hasUid ? "Video Call In-App" : "Akun tidak tersedia";
    const activeCallTitle = "Sedang dalam panggilan (akhiri panggilan untuk menelepon lagi)";
    const voiceTitle = inCall ? activeCallTitle : baseVoiceTitle;
    const videoTitle = inCall ? activeCallTitle : baseVideoTitle;
    const chatTitle = view.hasUid ? "Direct Message ke Widget" : "Akun tidak tersedia";
    const delTitle = view.canDel ? "Hapus Akun User" : "Akun tidak dapat dihapus";
    return `
          <div class="cad-profile-actions-bar">
            <button type="button" class="cad-profile-flat-action btn-report-party-call${dimCls}" title="${voiceTitle}" data-call-default-title="${baseVoiceTitle}" data-call-base-disabled="${baseCallDisabled}" aria-label="Voice Call" data-id="${_esc(reportId)}" data-party-role="${_esc(partyRole)}" data-user-id="${_esc(view.uid)}" data-call-mode="voice"${noCallAttr}>${_iconOr("SmartphoneBlue", "w-5 h-5", "Voice")}</button>
            <button type="button" class="cad-profile-flat-action btn-report-party-video-call${dimCls}" title="${videoTitle}" data-call-default-title="${baseVideoTitle}" data-call-base-disabled="${baseCallDisabled}" aria-label="Video Call" data-id="${_esc(reportId)}" data-party-role="${_esc(partyRole)}" data-user-id="${_esc(view.uid)}" data-call-mode="video"${noCallAttr}>${_iconOr("VideoFilledBlue", "w-5 h-5", "Video")}</button>
            <button type="button" class="cad-profile-flat-action btn-open-direct-message" title="${chatTitle}" aria-label="Direct Message ke Widget" data-user-id="${_esc(view.uid)}" data-display-name="${_esc(view.displayName)}"${noChatAttr}>${_iconOr("ChatBubbleFilledBlue", "w-5 h-5", "Chat")}</button>
            <button type="button" class="cad-profile-flat-action btn-report-party-delete" title="${delTitle}" aria-label="Hapus Akun" data-id="${_esc(reportId)}" data-party-role="${_esc(partyRole)}" data-user-id="${_esc(view.uid)}"${noDelAttr}>${_iconOr("Trash2FilledRed", "w-5 h-5", "Hapus")}</button>
          </div>`;
  }

  function renderPartyProfileSection(title, party, reportId, partyRole, deleteState = null) {
    const p = party || {};
    const view = _resolvePartyCardView(p);
    const bodyInert = (deleteState === "confirm" || deleteState === "deleting") ? ' inert aria-hidden="true"' : "";

    return `
      <div class="cad-mod-party-card bg-white font-['Plus_Jakarta_Sans','Inter',sans-serif]" data-report-id="${_esc(reportId)}" data-party-role="${_esc(partyRole)}">
        <div class="cad-mod-party-bar cad-navy-surface px-4 py-1.5 flex items-center justify-start gap-2 text-white font-bold text-xs"${bodyInert}>
          <span class="w-5 h-5 rounded-full inline-flex items-center justify-center bg-[#1d4ed8] border border-white/40 shrink-0">${_iconOr("User", "w-3 h-3 text-white", "")}</span>
          <span>${_esc(title)}</span>
        </div>
        <div class="cad-reporter-navy-band cad-navy-surface px-4 py-3 flex items-center gap-3"${bodyInert}>
          <div class="cad-reporter-avatar-circle w-10 h-10 rounded-full shrink-0 overflow-hidden bg-[#1d4ed8]">${_avatarInner(p, view.displayName)}</div>
          <div class="min-w-0 flex-1">
            <div class="text-white font-bold text-sm leading-snug truncate">${_esc(view.displayName)}</div>
            <div class="mt-0.5 text-white text-xs font-normal leading-tight truncate">Joined in ${_esc(view.joinedText)}</div>
          </div>
        </div>
        <div class="cad-reporter-white-band bg-white px-4 py-3.5 flex flex-col justify-between gap-2.5"${bodyInert}>
          <div class="cad-reporter-kv-grid text-xs text-gray-900">
            <span class="font-bold text-gray-900">Email</span><span class="font-normal text-gray-800 truncate">${_esc(view.emailText)}</span>
            <span class="font-bold text-gray-900">Total Request</span><span class="font-normal cad-stat-red">${_esc(view.reqText)}</span>
            <span class="font-bold text-gray-900">Total Volunteer</span><span class="font-normal cad-stat-green">${_esc(view.volText)}</span>
            <span class="font-bold text-gray-900">Status</span><span class="font-normal ${view.statusCls}">${view.statusText}</span>
            <span class="font-bold text-gray-900">Reported Accu.</span><span class="font-normal ${view.accuCls}">${_esc(view.accuRaw)}</span>
          </div>
          ${_renderPartyActions(reportId, partyRole, view)}
        </div>
        ${_renderBlurOverlay(reportId, partyRole, p, deleteState)}
      </div>`;
  }

  function _resolveDraftValue(item, draftText) {
    if (draftText !== null && draftText !== undefined) return String(draftText);
    const sentList = Array.isArray(item.dispatchedNotifications) ? item.dispatchedNotifications : [];
    return sentList.length ? "" : String(item.adminResponse || "");
  }

  function _renderRecipientBtn({ rid, role, label, party, selectedRecipient, fallbackInitials }) {
    const enabled = !party.deleted && Boolean(party.userId && party.userId !== "-");
    const isSel = selectedRecipient === role;
    const cls = isSel ? "is-selected" : "is-dimmed";
    const name = party.displayName || party.username || "-";
    const avatarName = party.displayName || party.username || fallbackInitials;
    const disabledAttr = !enabled ? ' disabled aria-disabled="true"' : "";
    return `<button type="button" class="cad-mod-circle-btn btn-select-report-recipient ${cls}" data-id="${_esc(rid)}" data-recipient="${role}" title="Kirim ke ${label}: ${_esc(name)}" aria-label="Pilih ${label}" aria-pressed="${isSel ? "true" : "false"}"${disabledAttr}>${_avatarInner(party, avatarName, true)}</button>`;
  }

  function renderSeparateResponseBox(item, selectedRecipient = null, draftText = null) {
    const rid = item.reportId;
    const draftVal = _resolveDraftValue(item, draftText);
    const rep = item.reporterUser || {};
    const tgt = item.reportedUser || {};
    const envDim = selectedRecipient ? "" : "is-dimmed";
    const envTitle = selectedRecipient ? "Kirim notifikasi ke widget pengguna" : "Pilih Reporter atau Reported terlebih dahulu";
    const envDisabled = !selectedRecipient ? 'disabled aria-disabled="true"' : "";
    const mailIcon = _iconOr("Mail", "w-5 h-5 stroke-[1.75]", "Kirim");
    return `
      <div class="cad-mod-separate-box space-y-2" data-report-id="${_esc(rid)}">
        <p class="text-xs text-gray-900 leading-relaxed text-justify">${_esc(rep.reportNarrative || tgt.reportedReason || "-")}</p>
        <div class="border-t cad-navy-border my-1"></div>
        <textarea class="input-admin-report-response w-full p-2 border border-gray-300 rounded text-xs bg-white text-gray-900 resize-none" rows="2" placeholder="Tuliskan pesan notifikasi ke Reporter atau Reported..." data-id="${_esc(rid)}">${_esc(draftVal)}</textarea>
        <div class="flex items-center justify-end gap-2 pt-1">
          ${_renderRecipientBtn({ rid, role: "reporter", label: "Reporter", party: rep, selectedRecipient, fallbackInitials: "RP" })}
          ${_renderRecipientBtn({ rid, role: "reported", label: "Reported", party: tgt, selectedRecipient, fallbackInitials: "TR" })}
          <button type="button" class="cad-mod-envelope-btn btn-send-report-response ${envDim}" data-id="${_esc(rid)}" title="${envTitle}" aria-label="Kirim Notifikasi Respon" ${envDisabled}>${mailIcon}</button>
        </div>
      </div>`;
  }

  root.CadModerationPartyCard = { renderPartyProfileSection, renderSeparateResponseBox };
  if (typeof module !== "undefined" && module.exports) module.exports = root.CadModerationPartyCard;
})(typeof globalThis !== "undefined" ? globalThis : window);
