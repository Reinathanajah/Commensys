/** Admin CAD Event Ticket Detail Involved Volunteers White Space & Inline Account Box Renderer. */
(function (root) {
  const BROADCAST_STATUSES = new Set([
    "broadcast", "broadcasting", "offered", "accepted", "assigned",
    "en_route", "arrived", "resolved", "closed",
  ]);

  const _esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));

  function _iconOr(name, cls, fallback) {
    return typeof root.iconSvg === "function" ? root.iconSvg(name, cls) : fallback;
  }

  function _safeAvatar(raw) {
    const s = String(raw || "").trim();
    return (/^data:image\/(png|jpeg|jpg|webp);base64,[A-Za-z0-9+/=]+$/i.test(s) || /^https?:\/\/\S+$/i.test(s)) ? s : "";
  }

  function _initials(name) {
    const clean = String(name || "RL").trim();
    const parts = clean.split(/\s+/).filter(Boolean);
    return parts.length >= 2 ? `${parts[0][0]}${parts[1][0]}`.toUpperCase() : clean.slice(0, 2).toUpperCase() || "RL";
  }

  function _formatJoined(iso) {
    const raw = String(iso || "").trim();
    if (!raw || raw === "-") return "-";
    const ms = Date.parse(/^\d{4}-\d{2}-\d{2}$/.test(raw) ? `${raw}T00:00:00Z` : raw);
    if (!Number.isFinite(ms)) return raw.slice(0, 10) || "-";
    const months = ["Januari", "Februari", "Maret", "April", "Mei", "Juni", "Juli", "Agustus", "September", "Oktober", "November", "Desember"];
    const d = new Date(ms);
    return `${d.getUTCDate()} ${months[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
  }

  function formatVolunteerChipName(raw) {
    const clean = String(raw || "Relawan").split("·")[0].trim() || "Relawan";
    if (clean.length <= 12) return clean;
    return `${clean.slice(0, 9).trimEnd()}...`;
  }

  function isTicketBroadcastingOrBeyond(inc) {
    if (!inc || typeof inc !== "object") return false;
    const st = String(inc.status || "").trim().toLowerCase();
    if (st === "acknowledged" || st === "queued_offline" || st === "triaged" || st === "cancelled") return false;
    if (BROADCAST_STATUSES.has(st)) return true;
    return Boolean(inc.stageTimestamps?.broadcast || inc.broadcastAt || inc.assignedTo);
  }

  function _pick(obj, keys, fallback = "") {
    for (const k of keys) {
      const val = obj?.[k];
      if (val !== undefined && val !== null && val !== "") return val;
    }
    return fallback;
  }

  function _pickNum(obj, keys) {
    for (const k of keys) {
      if (obj?.[k] !== undefined && obj?.[k] !== null) return Number(obj[k]);
    }
    return 0;
  }

  function _mergeWithDirectory(rawVol) {
    const uid = String(_pick(rawVol, ["user_id", "userId", "id"], "")).trim();
    const dir = Array.isArray(root.findUserDirectory) ? root.findUserDirectory : [];
    const match = uid ? dir.find((u) => String(_pick(u, ["userId", "user_id", "id"], "")) === uid) : null;
    const merged = match ? { ...match, ...rawVol } : { ...(rawVol || {}) };
    if (match) {
      for (const k of ["email", "joined_at", "joinedIn", "reportedAccu", "reported_accu", "avatar_data", "avatarData"]) {
        if ((merged[k] === undefined || merged[k] === null || merged[k] === "") && match[k]) merged[k] = match[k];
      }
    }
    const displayName = String(_pick(merged, ["display_name", "displayName", "username"], "Relawan Commensys")).trim();
    const isOnline = Boolean(_pick(merged, ["is_online", "isOnline"], false));
    const role = String(merged.role || "volunteer").trim().toLowerCase();
    const accuRaw = _pickNum(merged, ["reported_accu", "reportedAccu", "reported_count", "reportedCount"]);
    const rawColor = String(_pick(merged, ["avatar_color", "avatarColor"], "#1d4ed8"));
    return {
      userId: uid,
      displayName,
      username: String(_pick(merged, ["username"], uid || "-")),
      email: String(_pick(merged, ["email"], "-")),
      role,
      joinedText: _formatJoined(_pick(merged, ["joined_at", "joinedIn", "created_at"], "")),
      avatarData: _pick(merged, ["avatar_data", "avatarData"], null),
      avatarColor: /^#[0-9a-f]{6}$/i.test(rawColor) ? rawColor : "#1d4ed8",
      reqCount: _pickNum(merged, ["request_ticket_count", "requestTicketCount"]),
      volCount: _pickNum(merged, ["volunteering_done_count", "volunteeringDoneCount"]),
      isOnline,
      statusText: isOnline ? "Online" : "Offline",
      statusCls: isOnline ? "cad-stat-green text-[#15803d]" : "cad-stat-red text-[#dc2626]",
      accuRaw,
      accuCls: accuRaw > 0 ? "cad-stat-red text-[#dc2626]" : "text-gray-900",
      isBlocked: Boolean(_pick(merged, ["is_call_blocked", "isCallBlocked"], false)),
      canDelete: Boolean(uid) && role !== "admin" && merged.can_delete_user !== false && merged.canDeleteUser !== false,
    };
  }

  function _avatarInner(view, sizeCls = "cad-reporter-avatar-initials") {
    const src = _safeAvatar(view.avatarData);
    if (src) return `<img src="${_esc(src)}" alt="${_esc(view.displayName)}" class="cad-reporter-avatar-img w-full h-full object-cover rounded-full" />`;
    return `<span class="${sizeCls}" style="background-color:${view.avatarColor};">${_esc(_initials(view.displayName))}</span>`;
  }

  function _renderVolunteerChip(ticketId, rawVol) {
    const view = _mergeWithDirectory(rawVol);
    const shortName = formatVolunteerChipName(view.displayName);
    return `
      <button type="button" class="cad-vol-chip-card btn-open-ticket-volunteer" data-ticket-id="${_esc(ticketId)}" data-user-id="${_esc(view.userId)}" title="${_esc(view.displayName)}" aria-label="Lihat akun relawan ${_esc(view.displayName)}">
        <span class="cad-vol-chip-avatar" style="background-color:${view.avatarColor};">${_avatarInner(view, "cad-vol-chip-initials")}</span>
        <span class="cad-vol-chip-name">${_esc(shortName)}</span>
      </button>`;
  }

  function _renderBlurOverlay(ticketId, view, deleteState) {
    if (deleteState === "deleting") {
      return `
        <div class="cad-profile-blur-overlay" data-state="deleting" role="status" aria-live="polite">
          <div class="cad-del-buffer-spinner" aria-hidden="true"></div>
          <span class="mt-2.5 text-xs text-gray-800 font-normal">Menghapus akun...</span>
        </div>`;
    }
    if (deleteState !== "confirm") return "";
    const titleId = `cad-vol-del-title-${_esc(ticketId)}-${_esc(view.userId)}`;
    return `
      <div class="cad-profile-blur-overlay" data-state="confirm" role="dialog" aria-modal="true" aria-labelledby="${titleId}">
        <p id="${titleId}" class="cad-del-prompt-text">Delete user <strong class="cad-del-prompt-name">${_esc(view.displayName)}</strong> account?</p>
        <div class="cad-del-actions">
          <button type="button" class="cad-del-choice-yes btn-ticket-vol-confirm-delete" data-ticket-id="${_esc(ticketId)}" data-user-id="${_esc(view.userId)}">Yes</button>
          <button type="button" class="cad-del-choice-no btn-ticket-vol-cancel-delete" data-ticket-id="${_esc(ticketId)}" data-user-id="${_esc(view.userId)}">No</button>
        </div>
      </div>`;
  }

  function renderVolunteerAccountBox(ticketId, rawVol, deleteState = null) {
    const view = _mergeWithDirectory(rawVol);
    const backIcon = _iconOr("ChevronLeft", "w-4 h-4", "<");
    const bodyInert = (deleteState === "confirm" || deleteState === "deleting") ? ' inert aria-hidden="true"' : "";
    const baseCallDisabled = Boolean(!view.userId || view.isBlocked);
    const inCall = Boolean(view.userId && root.CadVoiceCall?.isUserBeingCalled?.(view.userId));
    const noCallAttr = (baseCallDisabled || inCall) ? ' disabled aria-disabled="true"' : "";
    const dimCls = inCall ? " is-call-active-dimmed" : "";
    const noDelAttr = !view.canDelete ? ' disabled aria-disabled="true"' : "";
    const baseVoiceTitle = view.isBlocked ? "Panggilan dinonaktifkan oleh privasi" : "Voice Call In-App (Commenmin)";
    const baseVideoTitle = view.isBlocked ? "Panggilan dinonaktifkan oleh privasi" : "Video Call In-App (Commenmin)";
    const activeCallTitle = "Sedang dalam panggilan (akhiri panggilan untuk menelepon lagi)";
    const voiceTitle = inCall ? activeCallTitle : baseVoiceTitle;
    const videoTitle = inCall ? activeCallTitle : baseVideoTitle;
    const delTitle = view.canDelete ? "Hapus Akun Relawan" : "Akun tidak dapat dihapus";
    return `
      <div class="cad-vol-account-card border cad-navy-border rounded overflow-hidden bg-white shadow-xs" data-ticket-vol-profile-id="${_esc(view.userId)}">
        <div class="cad-reporter-drawer cad-vol-account-drawer flex flex-col w-full bg-white font-['Plus_Jakarta_Sans','Inter',sans-serif]">
          <div class="cad-reporter-navy-band cad-navy-surface px-4 py-3 flex items-center justify-between gap-3"${bodyInert}>
            <div class="flex items-center gap-3 min-w-0 flex-1">
              <div class="cad-reporter-avatar-circle w-10 h-10 rounded-full shrink-0 overflow-hidden bg-[#1d4ed8]">${_avatarInner(view)}</div>
              <div class="min-w-0 flex-1">
                <div class="text-white font-bold text-sm leading-snug truncate">${_esc(view.displayName)}</div>
                <div class="mt-0.5 text-white text-xs font-normal leading-tight truncate">Joined in ${_esc(view.joinedText)}</div>
              </div>
            </div>
            <button type="button" class="btn-close-ticket-volunteer-profile cad-icon-btn-dark p-1.5 text-white rounded-full cursor-pointer transition-transform active:scale-95 shrink-0" title="Kembali ke Daftar Relawan" aria-label="Kembali ke Daftar Relawan" data-ticket-id="${_esc(ticketId)}" data-user-id="${_esc(view.userId)}">${backIcon}</button>
          </div>
          <div class="cad-reporter-white-band bg-white px-4 py-3.5 flex flex-col justify-between gap-3"${bodyInert}>
            <div class="cad-reporter-kv-grid grid grid-cols-[108px_1fr] gap-x-2 gap-y-2 text-xs text-gray-900 items-baseline">
              <span class="font-bold text-gray-900">Email</span><span class="font-normal text-gray-800 truncate">${_esc(view.email)}</span>
              <span class="font-bold text-gray-900">Total Request</span><span class="font-normal cad-stat-red text-[#dc2626]">${_esc(view.reqCount)}</span>
              <span class="font-bold text-gray-900">Total Volunteer</span><span class="font-normal cad-stat-green text-[#15803d]">${_esc(view.volCount)}</span>
              <span class="font-bold text-gray-900">Status</span><span class="font-normal ${view.statusCls}">${view.statusText}</span>
              <span class="font-bold text-gray-900">Reported Accu.</span><span class="font-normal ${view.accuCls}">${_esc(view.accuRaw)}</span>
            </div>
            <div class="cad-profile-actions-bar flex items-center justify-end gap-2.5 pt-1 self-end ml-auto">
              <button type="button" class="cad-profile-flat-action btn-ticket-vol-call${dimCls} p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="${voiceTitle}" data-call-default-title="${baseVoiceTitle}" data-call-base-disabled="${baseCallDisabled}" aria-label="Voice Call In-App" data-ticket-id="${_esc(ticketId)}" data-user-id="${_esc(view.userId)}" data-call-mode="voice"${noCallAttr}>${_iconOr("SmartphoneBlue", "w-5 h-5", "Voice")}</button>
              <button type="button" class="cad-profile-flat-action btn-ticket-vol-video-call${dimCls} p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="${videoTitle}" data-call-default-title="${baseVideoTitle}" data-call-base-disabled="${baseCallDisabled}" aria-label="Video Call In-App" data-ticket-id="${_esc(ticketId)}" data-user-id="${_esc(view.userId)}" data-call-mode="video"${noCallAttr}>${_iconOr("VideoFilledBlue", "w-5 h-5", "Video")}</button>
              <button type="button" class="cad-profile-flat-action btn-open-direct-message p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="Direct Message ke Widget" aria-label="Direct Message ke Widget" data-user-id="${_esc(view.userId)}" data-display-name="${_esc(view.displayName)}"${!view.userId ? ' disabled aria-disabled="true"' : ""}>${_iconOr("ChatBubbleFilledBlue", "w-5 h-5", "Chat")}</button>
              <button type="button" class="cad-profile-flat-action btn-ticket-vol-delete p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="${delTitle}" aria-label="Hapus Akun Relawan" data-ticket-id="${_esc(ticketId)}" data-user-id="${_esc(view.userId)}"${noDelAttr}>${_iconOr("Trash2FilledRed", "w-5 h-5", "Hapus")}</button>
            </div>
          </div>
          ${_renderBlurOverlay(ticketId, view, deleteState)}
        </div>
      </div>`;
  }

  function _resolveVolunteers(inc, cacheEntry) {
    const fromCache = cacheEntry?.data?.volunteers;
    if (Array.isArray(fromCache)) return fromCache;
    return [];
  }

  function _renderListPane(inc, volunteers, loading) {
    let bodyHtml;
    if (loading && !volunteers.length) {
      bodyHtml = `<div class="cad-vol-empty-state">Memuat daftar relawan...</div>`;
    } else if (!volunteers.length) {
      bodyHtml = `<div class="cad-vol-empty-state">Belum ada relawan yang mengambil event ini.</div>`;
    } else {
      bodyHtml = `
        <div class="cad-vol-scroll-bounds" role="region" aria-label="Daftar Relawan Terlibat">
          <div class="cad-vol-chip-grid">${volunteers.map((v) => _renderVolunteerChip(inc.id, v)).join("")}</div>
        </div>`;
    }
    return `
      <div class="cad-vol-list-shell">
        <div class="cad-vol-section-title">Volunteers</div>
        <div class="cad-vol-section-divider" aria-hidden="true"></div>
        ${bodyHtml}
      </div>`;
  }

  function renderTicketVolunteersInner(inc, opts = {}) {
    const cacheEntry = opts.cacheEntry !== undefined ? opts.cacheEntry : root.ticketParticipantsCache?.get?.(inc.id);
    const volunteers = _resolveVolunteers(inc, cacheEntry);
    const loading = Boolean(cacheEntry?.loading);
    const selectedUid = opts.selectedUserId !== undefined ? opts.selectedUserId : (root.selectedTicketVolunteerMap?.get?.(inc.id) || null);
    const slideDir = opts.slideDir !== undefined ? opts.slideDir : (root.__cadVolSlideDir?.get?.(inc.id) || "");
    const delMap = opts.deleteMap || root.ticketVolunteerDeleteState;
    const matchedVol = selectedUid ? volunteers.find((v) => String(_pick(v, ["user_id", "userId", "id"], "")) === String(selectedUid)) : null;
    const fallbackVol = !matchedVol && slideDir === "close" ? root.__cadVolLastProfile?.get?.(inc.id) : null;
    const activeVol = matchedVol || fallbackVol;
    const isOpen = Boolean(matchedVol);
    const settledCls = slideDir ? "" : "is-settled";
    const delKey = activeVol ? `${inc.id}:${String(_pick(activeVol, ["user_id", "userId", "id"], ""))}` : "";
    const profileHtml = activeVol ? renderVolunteerAccountBox(inc.id, activeVol, delMap?.get?.(delKey) || null) : "";

    return `
      <div class="cad-vol-slide-stage ${settledCls}" data-vol-ticket-id="${_esc(inc.id)}" data-profile-open="${isOpen}" data-slide-dir="${_esc(slideDir)}">
        <div class="cad-vol-slide-track">
          <div class="cad-vol-slide-pane cad-vol-profile-pane"${!isOpen ? ' inert aria-hidden="true"' : ""}>${profileHtml}</div>
          <div class="cad-vol-slide-pane cad-vol-list-pane"${isOpen ? ' inert aria-hidden="true"' : ""}>${_renderListPane(inc, volunteers, loading)}</div>
        </div>
      </div>`;
  }

  function renderTicketVolunteersSection(inc, opts = {}) {
    if (!isTicketBroadcastingOrBeyond(inc)) return "";
    return `
      <div class="cad-ticket-volunteers-box" data-ticket-id="${_esc(inc.id)}" role="region" aria-label="Relawan Terlibat">
        ${renderTicketVolunteersInner(inc, opts)}
      </div>`;
  }

  const api = {
    isTicketBroadcastingOrBeyond,
    formatVolunteerChipName,
    renderVolunteerAccountBox,
    renderTicketVolunteersInner,
    renderTicketVolunteersSection,
  };
  root.CadTicketVolunteersSection = api;
  root.renderTicketVolunteersSection = renderTicketVolunteersSection;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

