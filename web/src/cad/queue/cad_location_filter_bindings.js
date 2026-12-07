/** Cascading Wilayah + Auto-Locate Toggle & Mutual Exclusion Bindings for Admin CAD. */
(function (root) {
  function _spatial() {
    return root.CadLocationSpatial || (typeof require === "function" ? require("./cad_location_spatial.js") : null);
  }

  function _clearLeftSelection(s) {
    s.provinceId = ""; s.provinceName = "";
    s.regencyId = ""; s.regencyName = "";
    s.districtId = ""; s.districtName = "";
    s.villageId = ""; s.villageName = "";
    s.districts = []; s.villages = [];
    s.outerDistanceM = ""; s.boundaryRings = null; s.boundaryBbox = null;
  }

  function _clearRightSelection(s) {
    s.autoLocateEnabled = false;
    s.autoLocateSource = "";
    s.autoLocateAccuracyM = null;
    s.isAutoLocating = false;
    s.radiusM = "";
    root.CadAutoLocate?.invalidateSequence?.();
  }

  async function _ensureInitialLists() {
    const sp = _spatial();
    if (!sp || !root.ApiBridge?.fetchWilayahProvinces) return;
    const s = sp.getLocationFilterState();
    if (s.initialized) return;
    s.initialized = true;
    try {
      const [provRes, regRes] = await Promise.all([
        root.ApiBridge.fetchWilayahProvinces(),
        s.provinceId ? root.ApiBridge.fetchWilayahRegencies(s.provinceId) : root.ApiBridge.fetchWilayahRegencies(""),
      ]);
      if (Array.isArray(provRes?.items)) s.provinces = provRes.items;
      if (!s.provinceId && Array.isArray(regRes?.items)) s.regencies = regRes.items;
      root.render?.({});
    } catch (err) {
      s.initialized = false;
      console.warn?.("[CadGeo] init wilayah failed", err?.message || err);
    }
  }

  function _warnWilayah(lvl, fallback, err) {
    console.warn?.("[CADWilayah]", lvl, err?.message || err);
    return fallback;
  }

  function _bindChange(id, fn) {
    const el = document.getElementById(id);
    if (el) el.onchange = fn;
  }

  async function _onProvinceChange(sp, s, id) {
    _clearRightSelection(s);
    s.provinceId = id;
    s.provinceName = sp.findRegionItem(s.provinces, id)?.name || "";
    s.regencyId = ""; s.regencyName = ""; s.districtId = ""; s.districtName = "";
    s.villageId = ""; s.villageName = ""; s.districts = []; s.villages = [];
    s.regencies = await root.ApiBridge?.fetchWilayahRegencies?.(id)
      .then((r) => r?.items || [])
      .catch((err) => _warnWilayah("regencies", [], err));
    await sp.applySpatialFilterAndRefresh();
  }

  async function _onRegencyChange(sp, s, id) {
    const item = sp.findRegionItem(s.regencies, id);
    _clearRightSelection(s);
    s.regencyId = id;
    s.regencyName = item?.name || "";
    s.districtId = ""; s.districtName = ""; s.villageId = ""; s.villageName = ""; s.villages = [];
    if (item?.parent_id && item.parent_id !== s.provinceId) {
      s.provinceId = item.parent_id;
      s.provinceName = sp.findRegionItem(s.provinces, item.parent_id)?.name || s.provinceName;
      s.regencies = await root.ApiBridge?.fetchWilayahRegencies?.(item.parent_id)
        .then((r) => r?.items || s.regencies)
        .catch((err) => _warnWilayah("regencies_parent", s.regencies, err));
    }
    s.districts = id
      ? await root.ApiBridge?.fetchWilayahDistricts?.(id)
        .then((r) => r?.items || [])
        .catch((err) => _warnWilayah("districts", [], err))
      : [];
    await sp.applySpatialFilterAndRefresh();
  }

  async function _onDistrictChange(sp, s, id) {
    _clearRightSelection(s);
    s.districtId = id;
    s.districtName = sp.findRegionItem(s.districts, id)?.name || "";
    s.villageId = ""; s.villageName = "";
    s.villages = id
      ? await root.ApiBridge?.fetchWilayahVillages?.(id)
        .then((r) => r?.items || [])
        .catch((err) => _warnWilayah("villages", [], err))
      : [];
    await sp.applySpatialFilterAndRefresh();
  }

  async function _onVillageChange(sp, s, id) {
    _clearRightSelection(s);
    s.villageId = id;
    s.villageName = sp.findRegionItem(s.villages, id)?.name || "";
    await sp.applySpatialFilterAndRefresh();
  }

  async function _onAutoLocateClick(sp, s) {
    if (s.villageId || s.districtId || s.regencyId || s.provinceId) return;
    if (s.autoLocateEnabled) {
      _clearRightSelection(s);
      await sp.applySpatialFilterAndRefresh();
      return;
    }
    _clearLeftSelection(s);
    s.autoLocateEnabled = true;
    s.radiusM = "5000";
    s.centerLat = null;
    s.centerLng = null;
    s.resolvedLabel = "";
    s.isAutoLocating = true;
    root.render?.({});
    await sp.applySpatialFilterAndRefresh();
  }

  async function _clearWilayahLevel(s, lvl) {
    if (lvl === "village") { s.villageId = ""; s.villageName = ""; return; }
    if (lvl === "district") { s.districtId = ""; s.districtName = ""; s.villageId = ""; s.villageName = ""; s.villages = []; return; }
    if (lvl === "regency") { s.regencyId = ""; s.regencyName = ""; s.districtId = ""; s.districtName = ""; s.villageId = ""; s.villageName = ""; s.districts = []; s.villages = []; return; }
    if (lvl === "province") {
      _clearLeftSelection(s);
      s.regencies = await root.ApiBridge?.fetchWilayahRegencies?.("")
        .then((r) => r?.items || [])
        .catch((err) => _warnWilayah("regencies_reset", [], err));
    }
  }

  function _bindClearLocButtons(sp, s) {
    for (const clr of document.querySelectorAll?.(".btn-clear-loc-field") || []) {
      clr.onclick = async () => {
        await _clearWilayahLevel(s, clr.getAttribute("data-clear-level"));
        await sp.applySpatialFilterAndRefresh();
      };
    }
  }

  let _wheelDownAcc = 0, _wheelUpAcc = 0, _wheelResetTimer = null, _wheelCooldownUntil = 0;

  function setLocationFilterCollapsed(nextCollapsed, stateOverride = null) {
    const sp = _spatial();
    const s = stateOverride || sp?.getLocationFilterState?.();
    if (!s) return false;
    const next = Boolean(nextCollapsed);
    const changed = Boolean(s.collapsed) !== next;
    s.collapsed = next;
    const shell = document.getElementById?.("cad-location-filter-shell");
    const btn = document.getElementById?.("btn-toggle-location-filter");
    if (shell) shell.setAttribute?.("data-collapsed", next ? "true" : "false");
    if (btn) {
      btn.setAttribute?.("aria-expanded", next ? "false" : "true");
      btn.setAttribute?.("title", next ? "Buka Filter Lokasi" : "Tutup Filter Lokasi");
    }
    return changed;
  }

  function _canInnerScrollBoxAbsorb(target, deltaY) {
    const box = target?.closest?.(".cad-vol-scroll-bounds");
    if (!box || box.scrollHeight <= box.clientHeight + 2) return false;
    if (deltaY > 0) return box.scrollTop + box.clientHeight < box.scrollHeight - 2;
    if (deltaY < 0) return box.scrollTop > 2;
    return false;
  }

  function _resetWheelAccSoon() {
    if (_wheelResetTimer) clearTimeout(_wheelResetTimer);
    _wheelResetTimer = setTimeout(() => { _wheelDownAcc = 0; _wheelUpAcc = 0; }, 180);
  }

  function _handleWheelCollapseDown(e, s, dy, overShell, now) {
    if (overShell) e.preventDefault?.();
    if (now < _wheelCooldownUntil) return;
    _wheelUpAcc = 0;
    _wheelDownAcc += dy;
    if (_wheelDownAcc >= 16) {
      _wheelDownAcc = 0;
      _wheelCooldownUntil = now + 340;
      setLocationFilterCollapsed(true, s);
    }
  }

  function _handleWheelExpandUp(e, s, dy, overShell, now) {
    const ql = document.getElementById?.("queue-list");
    const atQueueTop = !ql || (ql.scrollTop || 0) <= 2;
    if (!overShell && !atQueueTop) return;
    if (overShell) e.preventDefault?.();
    if (now < _wheelCooldownUntil) return;
    _wheelDownAcc = 0;
    _wheelUpAcc += Math.abs(dy);
    if (_wheelUpAcc >= (overShell ? 14 : 32)) {
      _wheelUpAcc = 0;
      _wheelCooldownUntil = now + 340;
      setLocationFilterCollapsed(false, s);
    }
  }

  function _handleQueueColumnWheel(e, s) {
    const dy = Number(e?.deltaY) || 0, dx = Number(e?.deltaX) || 0;
    if (!dy || Math.abs(dy) < Math.abs(dx) || _canInnerScrollBoxAbsorb(e.target, dy)) return;
    const now = Date.now();
    const overShell = Boolean(e.target?.closest?.("#cad-location-filter-shell"));
    _resetWheelAccSoon();
    if (dy > 0 && !s.collapsed) _handleWheelCollapseDown(e, s, dy, overShell, now);
    else if (dy < 0 && s.collapsed) _handleWheelExpandUp(e, s, dy, overShell, now);
  }

  function _bindLocationCollapseControls(s) {
    const btnToggle = document.getElementById?.("btn-toggle-location-filter");
    if (btnToggle) {
      btnToggle.onclick = () => {
        _wheelDownAcc = 0; _wheelUpAcc = 0;
        _wheelCooldownUntil = Date.now() + 300;
        setLocationFilterCollapsed(!s.collapsed, s);
      };
    }
    const col = document.getElementById?.("cad-queue-column");
    if (col && typeof col.addEventListener === "function") {
      if (col.__cadLocWheelHandler) col.removeEventListener("wheel", col.__cadLocWheelHandler);
      col.__cadLocWheelHandler = (e) => _handleQueueColumnWheel(e, s);
      col.addEventListener("wheel", col.__cadLocWheelHandler, { passive: false });
    }
    const ql = document.getElementById?.("queue-list");
    if (ql) {
      ql.onscroll = () => {
        if (!s.collapsed && (ql.scrollTop || 0) > 8 && Date.now() > _wheelCooldownUntil) {
          _wheelCooldownUntil = Date.now() + 340;
          setLocationFilterCollapsed(true, s);
        }
      };
    }
  }

  function bindLocationFilterEvents() {
    if (typeof document === "undefined") return;
    const sp = _spatial();
    if (!sp) return;
    const s = sp.getLocationFilterState();
    _ensureInitialLists();

    _bindChange("select-filter-provinsi", (e) => _onProvinceChange(sp, s, String(e.target.value || "")));
    _bindChange("select-filter-kota", (e) => _onRegencyChange(sp, s, String(e.target.value || "")));
    _bindChange("select-filter-kecamatan", (e) => _onDistrictChange(sp, s, String(e.target.value || "")));
    _bindChange("select-filter-kelurahan", (e) => _onVillageChange(sp, s, String(e.target.value || "")));

    const btnAuto = document.getElementById("btn-auto-locate");
    if (btnAuto) btnAuto.onclick = () => _onAutoLocateClick(sp, s);

    _bindChange("select-filter-radius", async (e) => {
      if (!s.autoLocateEnabled) return;
      s.radiusM = String(e.target.value || "5000");
      await sp.applySpatialFilterAndRefresh();
    });
    _bindChange("select-filter-jarak-terluar", async (e) => {
      if (!s.districtId && !s.villageId) return;
      s.outerDistanceM = String(e.target.value || "");
      await sp.applySpatialFilterAndRefresh();
    });
    _bindClearLocButtons(sp, s);
    _bindLocationCollapseControls(s);
  }

  root.CadLocationFilterBindings = {
    bindLocationFilterEvents,
    setLocationFilterCollapsed,
    getFetchParams: () => _spatial()?.getFetchParams() || {},
    applySpatialFilterAndRefresh: () => _spatial()?.applySpatialFilterAndRefresh(),
  };
  root.bindLocationFilterEvents = bindLocationFilterEvents;
  if (typeof module !== "undefined" && module.exports) module.exports = root.CadLocationFilterBindings;
})(typeof globalThis !== "undefined" ? globalThis : window);
