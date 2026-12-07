/** Admin CAD Broadcast Message Section Renderer (Location Scope Parser, 0/500 Counter & Send Triangle). */
(function (root) {
  const MAX_BROADCAST_LEN = 500;
  const _esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));

  function _formatKm(meters) {
    const num = Number(meters);
    if (!Number.isFinite(num) || num <= 0) return "";
    const km = num / 1000;
    return Math.abs(km - Math.round(km)) < 1e-6 ? String(Math.round(km)) : km.toFixed(1).replace(/\.0$/, "");
  }

  function _resolveHierarchyLabel(s) {
    const parts = [s.villageName, s.districtName, s.regencyName, s.provinceName]
      .map((v) => String(v || "").trim())
      .filter(Boolean);
    if (parts.length) return `${parts.join(", ")}, Indonesia`;
    const fallback = String(s.resolvedLabel || "").trim();
    return fallback || "Indonesia";
  }

  function _resolveAutoLocateLabel(s, preview) {
    const fromPreview = String(preview?.location_label || "").trim();
    const raw = String(s.resolvedLabel || "").trim();
    const isGeneric = (v) => !v || ["lokasi perangkat aktif", "lokasi terdeteksi"].includes(v.toLowerCase());
    if (!isGeneric(raw)) return raw;
    if (!isGeneric(fromPreview)) return fromPreview;
    if (s.isAutoLocating) return "lokasi perangkat (mendeteksi alamat...)";
    if (Number.isFinite(s.centerLat) && Number.isFinite(s.centerLng)) {
      return `${Number(s.centerLat).toFixed(4)}, ${Number(s.centerLng).toFixed(4)}`;
    }
    return "lokasi perangkat (mendeteksi alamat...)";
  }

  function resolveBroadcastScopeSummary(filterState, preview = null) {
    const s = filterState || (typeof root.cadLocationFilter !== "undefined" ? root.cadLocationFilter : {}) || {};
    const hasSubCity = Boolean(s.villageId || s.districtId);
    const hasWilayah = Boolean(hasSubCity || s.regencyId || s.provinceId);
    const autoOn = !hasWilayah && Boolean(s.autoLocateEnabled);

    if (autoOn) {
      const radM = Number(s.radiusM) || 5000;
      const km = _formatKm(radM) || "5";
      const ready = !s.isAutoLocating && Number.isFinite(s.centerLat) && Number.isFinite(s.centerLng);
      return {
        scopeMode: "auto_locate_radius",
        locationLabel: _resolveAutoLocateLabel(s, preview),
        distanceClause: "dengan radius",
        distanceValue: `${km} Km`,
        canSendScope: ready,
        requiresOuterDistance: false,
      };
    }

    if (hasSubCity) {
      const km = _formatKm(s.outerDistanceM);
      const hasOuter = Boolean(km);
      return {
        scopeMode: "sub_city_outer",
        locationLabel: _resolveHierarchyLabel(s),
        distanceClause: "dengan jarak terluar",
        distanceValue: hasOuter ? `${km} Km` : "(pilih jarak terluar)",
        canSendScope: hasOuter,
        requiresOuterDistance: !hasOuter,
      };
    }

    if (s.regencyId || s.provinceId) {
      return {
        scopeMode: s.regencyId ? "regency" : "province",
        locationLabel: _resolveHierarchyLabel(s),
        distanceClause: "",
        distanceValue: "",
        canSendScope: true,
        requiresOuterDistance: false,
      };
    }

    return {
      scopeMode: "all_online",
      locationLabel: "seluruh pengguna online",
      distanceClause: "",
      distanceValue: "",
      canSendScope: true,
      requiresOuterDistance: false,
    };
  }

  function _renderTargetSentence(scope) {
    const distHtml = scope.distanceClause
      ? ` <strong class="font-bold text-gray-900">${_esc(scope.distanceClause)}</strong> <span class="font-normal cad-stat-red text-[#dc2626]">${_esc(scope.distanceValue)}</span>`
      : "";
    return `<p id="cad-broadcast-target-summary" class="text-xs leading-relaxed text-gray-900 m-0"><strong class="font-bold text-gray-900">Pesan akan terkirim</strong> <span class="font-normal text-gray-900">ke ${_esc(scope.locationLabel)}</span>${distHtml}</p>`;
  }

  function _renderOnlineHint(scope, preview) {
    if (scope.requiresOuterDistance) {
      return `<span id="cad-broadcast-online-count" class="text-[11px] font-normal cad-stat-red text-[#dc2626]">Pilih Jarak Terluar di panel kiri terlebih dahulu.</span>`;
    }
    if (preview && typeof preview.recipient_count === "number") {
      return `<span id="cad-broadcast-online-count" class="text-[11px] font-normal text-gray-500">${preview.recipient_count} pengguna online terdeteksi</span>`;
    }
    return `<span id="cad-broadcast-online-count" class="text-[11px] font-normal text-gray-400">Mendeteksi pengguna online...</span>`;
  }

  function renderBroadcastMessageSection(opts = {}) {
    const filterState = opts.filterState || root.cadLocationFilter || {};
    const preview = opts.preview !== undefined ? opts.preview : (root.adminBroadcastPreview || null);
    const rawDraft = opts.draft !== undefined ? String(opts.draft) : String(root.adminBroadcastDraft || "");
    const draft = rawDraft.length > MAX_BROADCAST_LEN ? rawDraft.slice(0, MAX_BROADCAST_LEN) : rawDraft;
    const sending = Boolean(opts.sending ?? root.adminBroadcastSending);
    const scope = resolveBroadcastScopeSummary(filterState, preview);
    const trimmedLen = draft.trim().length;
    const charCount = draft.length;
    const canSend = !sending && scope.canSendScope && trimmedLen > 0 && charCount <= MAX_BROADCAST_LEN;
    const dimCls = canSend ? "" : "is-dimmed";
    const disAttr = canSend ? "" : ' disabled aria-disabled="true"';
    const countCls = charCount >= MAX_BROADCAST_LEN ? "cad-stat-red text-[#dc2626]" : "text-gray-500";
    const sendTip = !scope.canSendScope
      ? "Lengkapi filter lokasi pada panel kiri terlebih dahulu"
      : (trimmedLen > 0 ? "Kirim Broadcast Message ke pengguna online" : "Tuliskan pesan terlebih dahulu");
    const triSvg = `<svg class="w-5 h-5" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M2.01 21L23 12 2.01 3 2 10l15 2-15 2z"/></svg>`;

    return `
      <div class="space-y-2 pt-3 border-t border-gray-200" id="cad-broadcast-message-section">
        <div class="cad-strip-black cad-navy-surface text-white px-3.5 py-1.5 rounded-md flex items-center justify-between">
          <h4 class="font-['Plus_Jakarta_Sans',sans-serif] font-bold text-white text-sm tracking-tight text-left">Broadcast Message</h4>
        </div>
        <div class="cad-broadcast-box space-y-2">
          ${_renderTargetSentence(scope)}
          <div class="flex items-center justify-between">${_renderOnlineHint(scope, preview)}</div>
          <div class="border-t cad-navy-border my-1"></div>
          <textarea id="input-admin-broadcast-message" maxlength="${MAX_BROADCAST_LEN}" rows="3" class="w-full p-2 border border-gray-300 rounded text-xs bg-white text-gray-900 resize-none focus:outline-none focus:border-blue-500 font-['Plus_Jakarta_Sans',sans-serif]" placeholder="Tuliskan pesan peringatan atau informasi untuk pengguna online...">${_esc(draft)}</textarea>
          <div class="flex items-center justify-between pt-0.5">
            <span id="cad-broadcast-char-count" class="text-[11px] font-normal tabular-nums ${countCls}">${charCount}/${MAX_BROADCAST_LEN}</span>
            <button type="button" id="btn-send-admin-broadcast" class="cad-broadcast-send-btn ${dimCls}" title="${_esc(sendTip)}" aria-label="Kirim Broadcast Message"${disAttr}>${triSvg}</button>
          </div>
        </div>
      </div>`;
  }

  const api = {
    MAX_BROADCAST_LEN,
    resolveBroadcastScopeSummary,
    renderTargetSentenceHtml: _renderTargetSentence,
    renderBroadcastMessageSection,
  };
  root.CadBroadcastMessageView = api;
  root.renderBroadcastMessageSection = renderBroadcastMessageSection;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

