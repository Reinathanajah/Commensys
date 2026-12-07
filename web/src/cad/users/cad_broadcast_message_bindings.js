/** Admin CAD Broadcast Message Input Guard, Preview Poller & Send Bindings. */
(function (root) {
  const MAX_LEN = 500;
  let _previewSeq = 0;

  const _doRender = () => (typeof root.render === "function" ? root.render : root.__commencysRenderAdmin)?.();

  function _wilayahFields(s, enabled) {
    const val = (k) => (enabled ? String(s[k] || "") : "");
    return {
      province_id: val("provinceId"),
      province_name: val("provinceName"),
      regency_id: val("regencyId"),
      regency_name: val("regencyName"),
      district_id: val("districtId"),
      district_name: val("districtName"),
      village_id: val("villageId"),
      village_name: val("villageName"),
    };
  }

  function _resolveRadiusM(s, autoOn) {
    if (autoOn) return Number(s.radiusM) || 5000;
    return Number.isFinite(s.effectiveRadiusM) ? s.effectiveRadiusM : null;
  }

  function buildBroadcastRequestPayload(filterState, message = "") {
    const s = filterState || root.cadLocationFilter || {};
    const hasSubCity = Boolean(s.villageId || s.districtId);
    const hasWilayah = Boolean(hasSubCity || s.regencyId || s.provinceId);
    const autoOn = !hasWilayah && Boolean(s.autoLocateEnabled);
    return {
      message: String(message || "").slice(0, MAX_LEN),
      auto_locate_enabled: autoOn,
      ..._wilayahFields(s, hasWilayah),
      center_lat: Number.isFinite(s.centerLat) ? s.centerLat : null,
      center_lng: Number.isFinite(s.centerLng) ? s.centerLng : null,
      radius_m: _resolveRadiusM(s, autoOn),
      outer_distance_m: hasSubCity && s.outerDistanceM ? Number(s.outerDistanceM) : null,
      location_label: String(s.resolvedLabel || "").trim(),
    };
  }

  function _syncBroadcastControlsDom(d, draft) {
    const scope = root.CadBroadcastMessageView?.resolveBroadcastScopeSummary?.(root.cadLocationFilter, root.adminBroadcastPreview)
      || { canSendScope: true };
    const len = draft.length;
    const canSend = !root.adminBroadcastSending && scope.canSendScope && draft.trim().length > 0 && len <= MAX_LEN;
    const countEl = d.getElementById("cad-broadcast-char-count");
    if (countEl) {
      countEl.textContent = `${len}/${MAX_LEN}`;
      countEl.classList?.toggle?.("cad-stat-red", len >= MAX_LEN);
      countEl.classList?.toggle?.("text-[#dc2626]", len >= MAX_LEN);
      countEl.classList?.toggle?.("text-gray-500", len < MAX_LEN);
    }
    const sendBtn = d.getElementById("btn-send-admin-broadcast");
    if (sendBtn) {
      sendBtn.disabled = !canSend;
      sendBtn.classList?.toggle?.("is-dimmed", !canSend);
      if (canSend) sendBtn.removeAttribute?.("aria-disabled");
      else sendBtn.setAttribute?.("aria-disabled", "true");
    }
  }

  function _isGenericBroadcastLabel(val) {
    const clean = String(val || "").trim().toLowerCase();
    return !clean || ["lokasi perangkat aktif", "lokasi terdeteksi", "indonesia"].includes(clean);
  }

  function _applyBroadcastPreviewDom(s, res) {
    if (s.autoLocateEnabled && res.location_label && !_isGenericBroadcastLabel(res.location_label) && _isGenericBroadcastLabel(s.resolvedLabel)) {
      s.resolvedLabel = String(res.location_label);
    }
    const d = root.document;
    const targetEl = d?.getElementById?.("cad-broadcast-target-summary");
    const view = root.CadBroadcastMessageView;
    if (targetEl && typeof view?.resolveBroadcastScopeSummary === "function" && typeof view?.renderTargetSentenceHtml === "function") {
      const html = view.renderTargetSentenceHtml(view.resolveBroadcastScopeSummary(s, res));
      const match = html.match(/^<p[^>]*>([\s\S]*)<\/p>$/);
      if (match) targetEl.innerHTML = match[1];
    }
    const hintEl = d?.getElementById?.("cad-broadcast-online-count");
    if (hintEl && !res.requires_outer_distance && typeof res.recipient_count === "number") {
      hintEl.textContent = `${res.recipient_count} pengguna online terdeteksi`;
    }
    const col = d?.getElementById?.("cad-detail-column");
    if (col) col.__cadLastHtml = null;
  }

  async function refreshBroadcastPreview(apiBridge = root.ApiBridge) {
    if (!apiBridge?.previewAdminBroadcast) return null;
    const s = root.cadLocationFilter || {};
    if (s.autoLocateEnabled && (s.isAutoLocating || !Number.isFinite(s.centerLat) || !Number.isFinite(s.centerLng))) {
      return null;
    }
    const seq = ++_previewSeq;
    try {
      const payload = buildBroadcastRequestPayload(s, "");
      delete payload.message;
      const res = await apiBridge.previewAdminBroadcast(payload);
      if (seq !== _previewSeq || !res) return null;
      root.adminBroadcastPreview = res;
      _applyBroadcastPreviewDom(s, res);
      return res;
    } catch (err) {
      console.debug?.("[CADBroadcast] preview skipped:", err?.message || err);
      return null;
    }
  }

  async function _handleSendBroadcast(d) {
    if (root.adminBroadcastSending) return;
    const raw = String(root.adminBroadcastDraft || "");
    const clean = raw.slice(0, MAX_LEN).trim();
    if (!clean) {
      root.showToast?.("Tuliskan pesan broadcast terlebih dahulu.", "info");
      return;
    }
    if (clean.length > MAX_LEN) {
      root.showToast?.(`Pesan broadcast maksimal ${MAX_LEN} karakter.`, "error");
      return;
    }
    const scope = root.CadBroadcastMessageView?.resolveBroadcastScopeSummary?.(root.cadLocationFilter, root.adminBroadcastPreview);
    if (scope && !scope.canSendScope) {
      root.showToast?.("Lengkapi filter lokasi pada panel kiri sebelum mengirim broadcast.", "info");
      return;
    }
    root.adminBroadcastSending = true;
    _syncBroadcastControlsDom(d, raw.slice(0, MAX_LEN));
    try {
      const payload = buildBroadcastRequestPayload(root.cadLocationFilter, clean);
      const res = await root.ApiBridge?.sendAdminBroadcastMessage?.(payload);
      const count = Number(res?.recipient_count ?? 0);
      root.adminBroadcastDraft = "";
      root.adminBroadcastPreview = { ...(root.adminBroadcastPreview || {}), recipient_count: count };
      const ta = d.getElementById("input-admin-broadcast-message");
      if (ta) ta.value = "";
      root.playConfirm?.();
      root.showToast?.(
        count > 0
          ? `Broadcast Message terkirim ke ${count} pengguna online.`
          : "Broadcast Message diproses (0 pengguna online pada cakupan lokasi ini).",
        count > 0 ? "success" : "info",
      );
      await Promise.allSettled([root.hydrateAuditLogsFromApi?.()]);
      _doRender();
    } catch (err) {
      root.showToast?.(`Gagal mengirim broadcast: ${err?.detail || err?.message || "HTTP error"}`, "error");
    } finally {
      root.adminBroadcastSending = false;
      _syncBroadcastControlsDom(d, String(root.adminBroadcastDraft || ""));
    }
  }

  function bindBroadcastMessageEvents() {
    const d = root.document;
    if (!d) return;
    const ta = d.getElementById("input-admin-broadcast-message");
    if (ta) {
      ta.oninput = (e) => {
        let next = String(e.target?.value ?? "");
        if (next.length > MAX_LEN) {
          next = next.slice(0, MAX_LEN);
          ta.value = next;
        }
        root.adminBroadcastDraft = next;
        _syncBroadcastControlsDom(d, next);
      };
    }
    const sendBtn = d.getElementById("btn-send-admin-broadcast");
    if (sendBtn) {
      sendBtn.onclick = () => _handleSendBroadcast(d);
    }
  }

  const api = { buildBroadcastRequestPayload, refreshBroadcastPreview, bindBroadcastMessageEvents };
  root.CadBroadcastMessageBindings = api;
  root.bindBroadcastMessageEvents = bindBroadcastMessageEvents;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

