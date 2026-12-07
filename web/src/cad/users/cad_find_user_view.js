/** Admin CAD Find User Section Renderer (8-Row Invisible Scroll & Identical Profile Card). */
(function (root) {
  const _esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));

  function _iconOr(name, cls, fallback) {
    return typeof root.iconSvg === "function" ? root.iconSvg(name, cls) : fallback;
  }

  function _safeAvatar(raw) {
    const s = String(raw || "").trim();
    return (/^data:image\/(png|jpeg|jpg|webp);base64,[A-Za-z0-9+/=]+$/i.test(s) || /^https?:\/\/\S+$/i.test(s)) ? s : "";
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

  function _initials(name) {
    const clean = String(name || "US").trim();
    const parts = clean.split(/\s+/).filter(Boolean);
    return parts.length >= 2 ? `${parts[0][0]}${parts[1][0]}`.toUpperCase() : clean.slice(0, 2).toUpperCase() || "US";
  }

  function _avatarInner(user, displayName) {
    const src = _safeAvatar(user?.avatarData || user?.avatar_data);
    if (src) return `<img src="${_esc(src)}" alt="${_esc(displayName)}" class="cad-reporter-avatar-img w-full h-full object-cover rounded-full" />`;
    const color = String(user?.avatarColor || user?.avatar_color || "");
    const bg = /^#[0-9a-f]{6}$/i.test(color) ? color : "#1d4ed8";
    return `<span class="cad-reporter-avatar-initials w-full h-full rounded-full flex items-center justify-center text-white font-bold text-xs select-none" style="background-color:${bg};">${_esc(_initials(displayName))}</span>`;
  }

  function _pick(obj, keys, fallback = "") {
    for (const k of keys) {
      const val = obj[k];
      if (val !== undefined && val !== null && val !== "") return val;
    }
    return fallback;
  }

  function _pickNum(obj, keys) {
    for (const k of keys) {
      if (obj[k] !== undefined && obj[k] !== null) return Number(obj[k]);
    }
    return 0;
  }

  function _normalizeUser(raw) {
    const u = raw || {};
    const uid = String(_pick(u, ["userId", "user_id", "id"], "")).trim();
    const displayName = String(_pick(u, ["displayName", "display_name", "username"], "Warga Siaga")).trim();
    const accuRaw = _pickNum(u, ["reportedAccu", "reportedCount", "reported_accu"]);
    const isOnline = Boolean(_pick(u, ["isOnline", "is_online"], false));
    const role = String(u.role || "reporter").trim().toLowerCase();
    return {
      userId: uid,
      displayName,
      username: String(_pick(u, ["username"], uid || "-")),
      email: _pick(u, ["email"], "-"),
      phone: u.phone || null,
      role,
      joinedText: _formatJoined(_pick(u, ["joinedIn", "joined_at", "created_at"], "")),
      avatarData: _pick(u, ["avatarData", "avatar_data"], null),
      avatarColor: _pick(u, ["avatarColor", "avatar_color"], "#1d4ed8"),
      reqText: String(_pickNum(u, ["requestTicketCount", "request_ticket_count"])),
      volText: String(_pickNum(u, ["volunteeringDoneCount", "volunteering_done_count"])),
      isOnline,
      statusText: isOnline ? "Online" : "Offline",
      statusCls: isOnline ? "cad-stat-green text-[#15803d]" : "cad-stat-red text-[#dc2626]",
      accuRaw,
      accuCls: accuRaw > 0 ? "cad-stat-red text-[#dc2626]" : "text-gray-900",
      isBlocked: Boolean(_pick(u, ["isCallBlocked", "is_call_blocked"], false)),
      canDelete: Boolean(uid) && role !== "admin" && u.canDeleteUser !== false && u.can_delete_user !== false,
    };
  }

  function filterFindUsers(list, query = "") {
    const items = Array.isArray(list) ? list : [];
    const q = String(query || "").trim().toLowerCase();
    if (!q) return items;
    return items.filter((u) => {
      const hay = [u?.displayName, u?.display_name, u?.username, u?.email, u?.userId, u?.user_id, u?.id]
        .map((v) => String(v || "").toLowerCase())
        .join(" ");
      return hay.includes(q);
    });
  }

  function _renderBlurOverlay(view, deleteState) {
    if (deleteState === "deleting") {
      return `<div class="cad-profile-blur-overlay" data-state="deleting" role="status" aria-live="polite"><div class="cad-del-buffer-spinner" aria-hidden="true"></div><span class="mt-2.5 text-xs text-gray-800 font-normal">Menghapus akun...</span></div>`;
    }
    if (deleteState !== "confirm") return "";
    return `
      <div class="cad-profile-blur-overlay" data-state="confirm" role="dialog" aria-modal="true" aria-labelledby="cad-find-del-title-${_esc(view.userId)}">
        <p id="cad-find-del-title-${_esc(view.userId)}" class="cad-del-prompt-text">Delete user <strong class="cad-del-prompt-name">${_esc(view.displayName)}</strong> account?</p>
        <div class="cad-del-actions">
          <button type="button" class="cad-del-choice-yes btn-find-user-confirm-delete" data-user-id="${_esc(view.userId)}">Yes</button>
          <button type="button" class="cad-del-choice-no btn-find-user-cancel-delete" data-user-id="${_esc(view.userId)}">No</button>
        </div>
      </div>`;
  }

  function renderFindUserProfileCard(rawUser, deleteState = null) {
    const view = _normalizeUser(rawUser);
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
    const delTitle = view.canDelete ? "Hapus Akun User" : "Akun tidak dapat dihapus";
    return `
      <div class="cad-find-user-profile-card border cad-navy-border rounded overflow-hidden bg-white shadow-xs" data-find-user-profile-id="${_esc(view.userId)}">
        <div class="cad-reporter-drawer flex flex-col w-full bg-white font-['Plus_Jakarta_Sans','Inter',sans-serif]">
          <div class="cad-reporter-navy-band cad-navy-surface px-4 py-3 flex items-center justify-between gap-3"${bodyInert}>
            <div class="flex items-center gap-3 min-w-0 flex-1">
              <div class="cad-reporter-avatar-circle w-10 h-10 rounded-full shrink-0 overflow-hidden bg-[#1d4ed8]">${_avatarInner(view, view.displayName)}</div>
              <div class="min-w-0 flex-1">
                <div class="text-white font-bold text-sm leading-snug truncate">${_esc(view.displayName)}</div>
                <div class="mt-0.5 text-white text-xs font-normal leading-tight truncate">Joined in ${_esc(view.joinedText)}</div>
              </div>
            </div>
            <button type="button" class="btn-close-find-user-profile cad-icon-btn-dark p-1.5 text-white rounded-full cursor-pointer transition-transform active:scale-95 shrink-0" title="Kembali ke Find User" aria-label="Kembali ke Find User" data-user-id="${_esc(view.userId)}">${backIcon}</button>
          </div>
          <div class="cad-reporter-white-band bg-white px-4 py-3.5 flex flex-col justify-between gap-3"${bodyInert}>
            <div class="cad-reporter-kv-grid grid grid-cols-[108px_1fr] gap-x-2 gap-y-2 text-xs text-gray-900 items-baseline">
              <span class="font-bold text-gray-900">Email</span><span class="font-normal text-gray-800 truncate">${_esc(view.email)}</span>
              <span class="font-bold text-gray-900">Total Request</span><span class="font-normal cad-stat-red text-[#dc2626]">${_esc(view.reqText)}</span>
              <span class="font-bold text-gray-900">Total Volunteer</span><span class="font-normal cad-stat-green text-[#15803d]">${_esc(view.volText)}</span>
              <span class="font-bold text-gray-900">Status</span><span class="font-normal ${view.statusCls}">${view.statusText}</span>
              <span class="font-bold text-gray-900">Reported Accu.</span><span class="font-normal ${view.accuCls}">${_esc(view.accuRaw)}</span>
            </div>
            <div class="cad-profile-actions-bar flex items-center justify-end gap-2.5 pt-1 self-end ml-auto">
              <button type="button" class="cad-profile-flat-action btn-find-user-call${dimCls} p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="${voiceTitle}" data-call-default-title="${baseVoiceTitle}" data-call-base-disabled="${baseCallDisabled}" aria-label="Voice Call In-App" data-user-id="${_esc(view.userId)}" data-call-mode="voice"${noCallAttr}>${_iconOr("SmartphoneBlue", "w-5 h-5", "Voice")}</button>
              <button type="button" class="cad-profile-flat-action btn-find-user-video-call${dimCls} p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="${videoTitle}" data-call-default-title="${baseVideoTitle}" data-call-base-disabled="${baseCallDisabled}" aria-label="Video Call In-App" data-user-id="${_esc(view.userId)}" data-call-mode="video"${noCallAttr}>${_iconOr("VideoFilledBlue", "w-5 h-5", "Video")}</button>
              <button type="button" class="cad-profile-flat-action btn-open-direct-message p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="Direct Message ke Widget" aria-label="Direct Message ke Widget" data-user-id="${_esc(view.userId)}" data-display-name="${_esc(view.displayName)}"${!view.userId ? ' disabled aria-disabled="true"' : ""}>${_iconOr("ChatBubbleFilledBlue", "w-5 h-5", "Chat")}</button>
              <button type="button" class="cad-profile-flat-action btn-find-user-delete p-1.5 bg-transparent border-0 shadow-none rounded hover:bg-gray-100 cursor-pointer transition-transform active:scale-95" title="${delTitle}" aria-label="Hapus Akun User" data-user-id="${_esc(view.userId)}"${noDelAttr}>${_iconOr("Trash2FilledRed", "w-5 h-5", "Hapus")}</button>
            </div>
          </div>
          ${_renderBlurOverlay(view, deleteState)}
        </div>
      </div>`;
  }

  function renderFindUserRow(rawUser) {
    const view = _normalizeUser(rawUser);
    const chevron = _iconOr("ChevronRight", "w-4 h-4", ">");
    return `
      <div class="cad-find-user-row flex items-center justify-between gap-2.5 cursor-pointer select-none rounded hover:bg-gray-50 transition-colors" data-user-id="${_esc(view.userId)}">
        <div class="flex items-center gap-2.5 min-w-0 flex-1">
          <div class="cad-find-user-avatar shrink-0 overflow-hidden rounded-full bg-[#1d4ed8]">${_avatarInner(view, view.displayName)}</div>
          <span class="text-xs font-semibold text-gray-900 truncate">${_esc(view.displayName)}</span>
        </div>
        <button type="button" class="btn-open-find-user-profile p-1 bg-transparent border-0 text-gray-500 hover:text-gray-900 cursor-pointer shrink-0 flex items-center justify-center" title="Lihat Profil ${_esc(view.displayName)}" aria-label="Lihat Profil ${_esc(view.displayName)}" data-user-id="${_esc(view.userId)}">${chevron}</button>
      </div>`;
  }

  function _renderFindUserItem(rawUser, selId, delMap, slideMap) {
    const uid = String(_pick(rawUser || {}, ["userId", "user_id", "id"], "")).trim();
    const isSelected = Boolean(selId && uid === String(selId));
    const slideDir = slideMap?.get?.(uid) || "";
    const rowHtml = renderFindUserRow(rawUser);
    if (!isSelected && slideDir !== "close") return rowHtml;
    const profileHtml = renderFindUserProfileCard(rawUser, delMap?.get?.(uid) || null);
    const settledCls = slideDir ? "" : "is-settled";
    return `
      <div class="cad-find-user-slide-stage ${settledCls}" data-find-stage-user-id="${_esc(uid)}" data-profile-open="${isSelected}" data-slide-dir="${_esc(slideDir)}">
        <div class="cad-find-user-slide-track">
          <div class="cad-find-user-slide-pane cad-find-profile-pane"${!isSelected ? ' inert aria-hidden="true"' : ""}>${profileHtml}</div>
          <div class="cad-find-user-slide-pane cad-find-row-pane"${isSelected ? ' inert aria-hidden="true"' : ""}>${rowHtml}</div>
        </div>
      </div>`;
  }

  function renderFindUserSection(opts = {}) {
    const users = Array.isArray(opts.users) ? opts.users : (Array.isArray(root.findUserDirectory) ? root.findUserDirectory : []);
    const query = opts.query !== undefined ? String(opts.query) : String(root.findUserSearchQuery || "");
    const selId = opts.selectedUserId !== undefined ? opts.selectedUserId : (root.selectedFindUserId || null);
    const delMap = opts.deleteMap || root.findUserDeleteState;
    const slideMap = opts.slideMap || root.__cadFindUserSlideDir;
    const filtered = filterFindUsers(users, query);
    const hasExpanded = Boolean(selId && filtered.some((u) => String(_pick(u || {}, ["userId", "user_id", "id"], "")) === String(selId)));
    const searchIcon = _iconOr("Search", "w-3.5 h-3.5 text-gray-400", "");
    const listCls = hasExpanded ? "cad-find-user-list has-expanded-profile" : "cad-find-user-list";
    const bodyHtml = filtered.length
      ? `<div id="find-user-list" class="${listCls}" role="region" aria-label="Daftar Pengguna">${filtered.map((u) => _renderFindUserItem(u, selId, delMap, slideMap)).join("")}</div>`
      : `<div id="find-user-list" class="${listCls}" role="region" aria-label="Daftar Pengguna"><div class="py-5 text-center text-xs text-gray-400 font-['Plus_Jakarta_Sans',sans-serif]">${query.trim() ? "Akun tidak ditemukan." : "Belum ada akun pengguna terdaftar."}</div></div>`;
    return `
      <div class="space-y-2 pt-3 border-t border-gray-200" id="cad-find-user-section">
        <div class="cad-strip-black cad-navy-surface text-white px-3.5 py-1.5 rounded-md flex items-center justify-between">
          <h4 class="font-['Plus_Jakarta_Sans',sans-serif] font-bold text-white text-sm tracking-tight text-left">Find User</h4>
        </div>
        <div class="relative">
          <div class="absolute inset-y-0 left-0 pl-2.5 flex items-center pointer-events-none text-gray-400">${searchIcon}</div>
          <input id="input-find-user-search" type="text" value="${_esc(query)}" placeholder="Cari nama pengguna, username, email..." class="w-full bg-white border border-gray-300 rounded px-2.5 pl-8 py-1.5 text-xs text-gray-800 placeholder-gray-400 focus:outline-none focus:border-blue-500 font-['Plus_Jakarta_Sans',sans-serif]" />
        </div>
        ${bodyHtml}
      </div>`;
  }

  const api = { filterFindUsers, renderFindUserRow, renderFindUserProfileCard, renderFindUserSection };
  root.CadFindUserView = api;
  root.renderFindUserSection = renderFindUserSection;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

