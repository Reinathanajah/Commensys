/** CAD Inline Reporter Profile Card Renderer (1:3 Navy/White Split, Flat Actions & Blur Delete Confirmation). */
(function (root) {
  function _esc(v) {
    return typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? "");
  }

  function _safeAvatarSrc(raw) {
    const s = String(raw || "").trim();
    if (/^data:image\/(png|jpeg|jpg|webp);base64,[A-Za-z0-9+/=]+$/i.test(s)) return s;
    if (/^https?:\/\/\S+$/i.test(s)) return s;
    return "";
  }

  function _formatJoinedDate(iso) {
    const raw = String(iso || "").trim();
    if (!raw) return "-";
    const ms = Date.parse(/^\d{4}-\d{2}-\d{2}$/.test(raw) ? `${raw}T00:00:00Z` : raw);
    if (!Number.isFinite(ms)) return raw.slice(0, 10) || "-";
    const months = ["Januari", "Februari", "Maret", "April", "Mei", "Juni", "Juli", "Agustus", "September", "Oktober", "November", "Desember"];
    const d = new Date(ms);
    return `${d.getUTCDate()} ${months[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
  }

  function _initialsFrom(name) {
    const clean = String(name || "Pelapor").trim();
    const parts = clean.split(/\s+/).filter(Boolean);
    return parts.length >= 2 ? `${parts[0][0]}${parts[1][0]}`.toUpperCase() : clean.slice(0, 2).toUpperCase() || "PL";
  }

  function _renderAvatarCircle(profile, displayName) {
    const src = _safeAvatarSrc(profile?.avatar_data);
    if (src) return `<img src="${_esc(src)}" alt="${_esc(displayName)}" class="cad-reporter-avatar-img w-full h-full object-cover rounded-full" />`;
    const bg = /^#[0-9a-f]{6}$/i.test(String(profile?.avatar_color || "")) ? profile.avatar_color : "#1d4ed8";
    return `<span class="cad-reporter-avatar-initials w-full h-full rounded-full flex items-center justify-center text-white font-bold text-xs tracking-wide select-none" style="background-color:${bg};">${_esc(_initialsFrom(displayName))}</span>`;
  }

  function _renderBlurOverlay(incId, userId, displayName, deleteState) {
    if (deleteState === "deleting") {
      return `
        <div class="cad-profile-blur-overlay" data-state="deleting" role="status" aria-live="polite">
          <div class="cad-del-buffer-spinner" aria-hidden="true"></div>
          <span class="mt-2.5 text-xs text-gray-800 font-normal">Menghapus akun...</span>
        </div>`;
    }
    if (deleteState !== "confirm") return "";
    return `
      <div class="cad-profile-blur-overlay" data-state="confirm" role="dialog" aria-modal="true" aria-labelledby="cad-del-title-${_esc(incId)}">
        <p id="cad-del-title-${_esc(incId)}" class="cad-del-prompt-text">Delete user <strong class="cad-del-prompt-name">${_esc(displayName)}</strong> account?</p>
        <div class="cad-del-actions">
          <button type="button" class="cad-del-choice-yes btn-confirm-delete-user" data-id="${_esc(incId)}" data-user-id="${_esc(userId)}">Yes</button>
          <button type="button" class="cad-del-choice-no btn-cancel-delete-user" data-id="${_esc(incId)}">No</button>
        </div>
      </div>`;
  }

  function _iconOr(name, cls, fallback) {
    return typeof root.iconSvg === "function" ? root.iconSvg(name, cls) : fallback;
  }

  function _firstVal(items, fallback) {
    for (const v of items) {
      if (v) return v;
    }
    return fallback;
  }

  function _resolveReporterDisplayName(prof, inc) {
    const rawName = _firstVal([prof.display_name, inc?.reporterName], "Warga Siaga");
    if (typeof root.formatReporterNameWithoutRole === "function") {
      return root.formatReporterNameWithoutRole(rawName) || "Warga Siaga";
    }
    return String(rawName).split("·")[0].trim() || "Warga Siaga";
  }

  function _resolveReporterView(inc, cacheEntry) {
    const prof = cacheEntry?.data && !cacheEntry.data.error ? cacheEntry.data : {};
    const isOnline = Boolean(prof.is_online ?? inc?.reporterIsOnline);
    const targetUserId = String(_firstVal([prof.user_id, inc?.reporter_ref, inc?.reporterRef], ""));
    return {
      prof,
      displayName: _resolveReporterDisplayName(prof, inc),
      joinedText: _formatJoinedDate(_firstVal([prof.joined_at, inc?.reporterJoinedAt, inc?.createdAt, inc?.created_at], "")),
      emailText: _firstVal([prof.email, inc?.reporterEmail, inc?.reporter_email], "-"),
      reqCount: Number(prof.request_ticket_count ?? inc?.reporterRequestCount ?? 1),
      volCount: Number(prof.volunteering_done_count ?? inc?.reporterVolunteerCount ?? 0),
      statusText: isOnline ? "Online" : "Offline",
      statusCls: isOnline ? "cad-stat-green text-[#15803d]" : "cad-stat-red text-[#dc2626]",
      isBlocked: Boolean(prof.is_call_blocked || inc?.isCallBlocked),
      targetUserId,
      userDeletable: Boolean(targetUserId) && prof.user_exists !== false && prof.can_delete_user !== false,
    };
  }

  function _renderProfileActions(incId, view) {
    const baseCallDisabled = Boolean(view.isBlocked || !view.targetUserId);
    const inCall = Boolean(view.targetUserId && root.CadVoiceCall?.isUserBeingCalled?.(view.targetUserId));
    const disabledCall = (baseCallDisabled || inCall) ? ' disabled aria-disabled="true"' : "";
    const dimCls = inCall ? " is-call-active-dimmed" : "";
    const disabledChat = (!view.targetUserId || view.prof?.user_exists === false) ? ' disabled aria-disabled="true"' : "";
    const disabledDel = !view.userDeletable ? ' disabled aria-disabled="true"' : "";
    const baseVoiceTitle = view.isBlocked ? "Panggilan dinonaktifkan oleh privasi" : "Voice Call In-App (Commenmin)";
    const baseVideoTitle = view.isBlocked ? "Panggilan dinonaktifkan oleh privasi" : "Video Call In-App (Commenmin)";
    const activeCallTitle = "Sedang dalam panggilan (akhiri panggilan untuk menelepon lagi)";
    const voiceTitle = inCall ? activeCallTitle : baseVoiceTitle;
    const videoTitle = inCall ? activeCallTitle : baseVideoTitle;
    const chatTitle = disabledChat ? "Akun tidak tersedia untuk Direct Message" : "Direct Message ke Widget";
    const delTitle = view.userDeletable ? "Hapus Akun Pelapor" : "Akun tidak dapat dihapus";
    const baseAttr = ` data-user-id="${_esc(view.targetUserId)}" data-call-base-disabled="${baseCallDisabled}"`;
    return `
          <div class="cad-profile-actions-bar flex items-center justify-end gap-2.5 pt-1 self-end ml-auto">
            <button type="button" class="cad-profile-flat-action btn-profile-call-reporter${dimCls} p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="${voiceTitle}" data-call-default-title="${baseVoiceTitle}" aria-label="Voice Call In-App" data-id="${_esc(incId)}"${baseAttr} data-call-mode="voice"${disabledCall}>${_iconOr("SmartphoneBlue", "w-5 h-5", "Voice")}</button>
            <button type="button" class="cad-profile-flat-action btn-profile-video-call-reporter${dimCls} p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="${videoTitle}" data-call-default-title="${baseVideoTitle}" aria-label="Video Call In-App" data-id="${_esc(incId)}"${baseAttr} data-call-mode="video"${disabledCall}>${_iconOr("VideoFilledBlue", "w-5 h-5", "Video")}</button>
            <button type="button" class="cad-profile-flat-action btn-open-direct-message p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="${chatTitle}" aria-label="Direct Message ke Widget" data-user-id="${_esc(view.targetUserId)}" data-display-name="${_esc(view.displayName)}"${disabledChat}>${_iconOr("ChatBubbleFilledBlue", "w-5 h-5", "Chat")}</button>
            <button type="button" class="cad-profile-flat-action btn-profile-delete-user p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="${delTitle}" aria-label="Hapus Akun Pelapor" data-id="${_esc(incId)}" data-user-id="${_esc(view.targetUserId)}"${disabledDel}>${_iconOr("Trash2FilledRed", "w-5 h-5", "Hapus")}</button>
          </div>`;
  }

  function renderReporterProfilePane(inc, cacheEntry, deleteState = null) {
    const view = _resolveReporterView(inc, cacheEntry);
    const backIcon = _iconOr("ChevronLeft", "w-4 h-4", "<");
    const bodyInert = (deleteState === "confirm" || deleteState === "deleting") ? ' inert aria-hidden="true"' : "";

    return `
      <div class="cad-reporter-drawer flex flex-col w-full bg-white font-['Plus_Jakarta_Sans','Inter',sans-serif]">
        <div class="cad-reporter-navy-band cad-navy-surface px-4 py-3 flex items-center justify-between gap-3"${bodyInert}>
          <div class="flex items-center gap-3 min-w-0 flex-1">
            <div class="cad-reporter-avatar-circle w-10 h-10 rounded-full shrink-0 overflow-hidden bg-[#1d4ed8]">${_renderAvatarCircle(view.prof, view.displayName)}</div>
            <div class="min-w-0 flex-1">
              <div class="text-white font-bold text-sm leading-snug truncate">${_esc(view.displayName)}</div>
              <div class="mt-0.5 text-white text-xs font-normal leading-tight truncate">Joined in ${_esc(view.joinedText)}</div>
            </div>
          </div>
          <button type="button" class="btn-close-reporter-profile cad-icon-btn-dark p-1.5 text-white rounded-full cursor-pointer transition-transform active:scale-95 shrink-0" title="Kembali ke Detail Tiket" aria-label="Kembali ke Detail Tiket" data-id="${_esc(inc.id)}">${backIcon}</button>
        </div>
        <div class="cad-reporter-white-band bg-white px-4 py-3.5 flex flex-col justify-between gap-3"${bodyInert}>
          <div class="cad-reporter-kv-grid grid grid-cols-[108px_1fr] gap-x-2 gap-y-2 text-xs text-gray-900 items-baseline">
            <span class="font-bold text-gray-900">Email</span><span class="font-normal text-gray-800 truncate">${_esc(view.emailText)}</span>
            <span class="font-bold text-gray-900">Total Request</span><span class="font-normal cad-stat-red text-[#dc2626]">${_esc(view.reqCount)}</span>
            <span class="font-bold text-gray-900">Total Volunteer</span><span class="font-normal cad-stat-green text-[#15803d]">${_esc(view.volCount)}</span>
            <span class="font-bold text-gray-900">Status</span><span class="font-normal ${view.statusCls}">${view.statusText}</span>
          </div>
          ${_renderProfileActions(inc.id, view)}
        </div>
        ${_renderBlurOverlay(inc.id, view.targetUserId, view.displayName, deleteState)}
      </div>`;
  }

  root.renderReporterProfilePane = renderReporterProfilePane;
  if (typeof module !== "undefined" && module.exports) module.exports = { renderReporterProfilePane };
})(typeof globalThis !== "undefined" ? globalThis : window);
