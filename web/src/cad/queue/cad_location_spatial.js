/** Spatial Location + Sub-City Outer Boundary + Auto-Locate Query Orchestrator. */
(function (root) {
  function getLocationFilterState() {
    if (!root.cadLocationFilter || typeof root.cadLocationFilter !== "object") {
      root.cadLocationFilter = {
        provinceId: "", provinceName: "", regencyId: "", regencyName: "",
        districtId: "", districtName: "", villageId: "", villageName: "",
        radiusM: "", outerDistanceM: "", boundaryRings: null, boundaryBbox: null,
        autoLocateEnabled: false, autoLocateSource: "", autoLocateAccuracyM: null, isAutoLocating: false,
        centerLat: null, centerLng: null, zoom: null,
        effectiveRadiusM: null, resolvedLevel: "", resolvedLabel: "",
        provinces: [], regencies: [], districts: [], villages: [], initialized: false, requestSeq: 0,
      };
    }
    return root.cadLocationFilter;
  }

  function radiusToZoom(m) {
    const r = Number(m) || 0;
    return r <= 2500 ? 14 : r <= 6000 ? 13 : r <= 12000 ? 12 : 11;
  }

  function findRegionItem(list, id) {
    return (Array.isArray(list) ? list : []).find((x) => String(x?.id || "") === String(id || "")) || null;
  }

  function _firstRegionName(s) {
    for (const name of [s.villageName, s.districtName, s.regencyName, s.provinceName]) {
      if (name) return name;
    }
    return "";
  }

  function _buildWilayahFetchParams(s, hasSubCity) {
    const out = {};
    if (Number.isFinite(s.centerLat) && Number.isFinite(s.centerLng)) {
      out.center_lat = s.centerLat;
      out.center_lng = s.centerLng;
    }
    if (hasSubCity && s.outerDistanceM) {
      out.radius_m = Number(s.outerDistanceM);
      out.region_code = s.villageId || s.districtId;
    }
    if (s.resolvedLevel) out.admin_level = s.resolvedLevel;
    const regName = _firstRegionName(s);
    if (regName) out.region_name = regName;
    return out;
  }

  function getFetchParams() {
    const s = getLocationFilterState();
    if (s.autoLocateEnabled && Number.isFinite(s.centerLat) && Number.isFinite(s.centerLng)) {
      return { center_lat: s.centerLat, center_lng: s.centerLng, radius_m: Number(s.radiusM) || 5000, admin_level: "radius" };
    }
    const hasSubCity = Boolean(s.villageId || s.districtId);
    if (hasSubCity && !s.outerDistanceM) return null;
    if (!hasSubCity && !s.regencyId && !s.provinceId) return {};
    return _buildWilayahFetchParams(s, hasSubCity);
  }

  async function _resolveAutoLocateCoords(s) {
    const rad = Number(s.radiusM) || 5000;
    const locator = root.CadAutoLocate || (typeof require === "function" ? require("./cad_auto_locate.js") : null);
    const isGen = (v) => (locator?.isGenericLabel ? locator.isGenericLabel(v) : !v || String(v).trim().toLowerCase() === "lokasi perangkat aktif");
    if (Number.isFinite(s.centerLat) && Number.isFinite(s.centerLng)) {
      let label = String(s.resolvedLabel || "").trim();
      if (isGen(label) && typeof locator?.resolveBrowserLabel === "function") {
        label = await locator.resolveBrowserLabel(s.centerLat, s.centerLng);
      }
      return { lat: s.centerLat, lng: s.centerLng, zoom: radiusToZoom(rad), effectiveRadiusM: rad, level: "radius", label: label || `${s.centerLat.toFixed(4)}, ${s.centerLng.toFixed(4)}`, boundaryRings: null, boundaryBbox: null };
    }
    const loc = await locator?.locateCurrentDevice?.();
    if (!loc?.resolved || !Number.isFinite(loc.lat) || !Number.isFinite(loc.lng)) return null;
    s.autoLocateSource = String(loc.source || "");
    s.autoLocateAccuracyM = loc.accuracy_m ?? null;
    return { lat: loc.lat, lng: loc.lng, zoom: radiusToZoom(rad), effectiveRadiusM: rad, level: "radius", label: loc.label || `${loc.lat.toFixed(4)}, ${loc.lng.toFixed(4)}`, boundaryRings: null, boundaryBbox: null };
  }

  async function _resolveWilayahApiCoords(s) {
    if (typeof root.ApiBridge?.resolveWilayahScope !== "function") return null;
    try {
      const res = await root.ApiBridge.resolveWilayahScope({
        province_id: s.provinceId, province_name: s.provinceName, regency_id: s.regencyId, regency_name: s.regencyName,
        district_id: s.districtId, district_name: s.districtName, village_id: s.villageId, village_name: s.villageName,
        radius_m: s.outerDistanceM || undefined,
      });
      if (!res?.resolved || !Number.isFinite(res.lat) || !Number.isFinite(res.lng)) return null;
      return {
        lat: Number(res.lat), lng: Number(res.lng), zoom: Number(res.zoom) || 12,
        effectiveRadiusM: Number(res.effective_radius_m) || 25000,
        level: String(res.level || ""), label: String(res.label || ""),
        boundaryRings: Array.isArray(res.boundary_rings) && res.boundary_rings.length ? res.boundary_rings : null,
        boundaryBbox: Array.isArray(res.bbox) && res.bbox.length === 4 ? res.bbox : null,
      };
    } catch (err) {
      console.warn?.("[CadGeo] resolveWilayahScope failed", err?.message || err);
      return null;
    }
  }

  function _resolveLocalFallbackCoords(s) {
    const item = findRegionItem(s.villages, s.villageId) || findRegionItem(s.districts, s.districtId)
      || findRegionItem(s.regencies, s.regencyId) || findRegionItem(s.provinces, s.provinceId);
    if (!Number.isFinite(item?.lat) || !Number.isFinite(item?.lng)) return null;
    const level = s.villageId ? "village" : s.districtId ? "district" : "";
    return { lat: item.lat, lng: item.lng, zoom: 12, effectiveRadiusM: 25000, level, label: item.name || "", boundaryRings: null, boundaryBbox: null };
  }

  async function resolveScopeCoords(s) {
    if (s.autoLocateEnabled) return _resolveAutoLocateCoords(s);
    const fromApi = await _resolveWilayahApiCoords(s);
    return fromApi || _resolveLocalFallbackCoords(s);
  }

  function _resetSpatialCoords(s) {
    s.centerLat = null; s.centerLng = null; s.zoom = null; s.effectiveRadiusM = null;
    s.resolvedLevel = ""; s.resolvedLabel = ""; s.isAutoLocating = false;
  }

  function _applyResolvedScope(s, resolved) {
    s.centerLat = resolved.lat; s.centerLng = resolved.lng; s.zoom = resolved.zoom;
    s.effectiveRadiusM = resolved.effectiveRadiusM; s.resolvedLevel = resolved.level; s.resolvedLabel = resolved.label;
    s.boundaryRings = resolved.boundaryRings; s.boundaryBbox = resolved.boundaryBbox;
    const visRad = s.autoLocateEnabled ? (Number(s.radiusM) || 5000) : (s.outerDistanceM ? Number(s.outerDistanceM) : null);
    return { lat: resolved.lat, lng: resolved.lng, zoom: resolved.zoom, radiusM: visRad, bbox: resolved.boundaryBbox, label: resolved.label };
  }

  async function _refreshSpatialIncidents(s, seq) {
    const queryParams = getFetchParams();
    if (queryParams === null || typeof root.ApiBridge?.fetchIncidents !== "function" || typeof root.eventBus?.replaceIncidents !== "function") {
      return true;
    }
    try {
      const rows = await root.ApiBridge.fetchIncidents(queryParams);
      if (seq !== s.requestSeq) return false;
      await root.CadMotion?.collapseSelector?.("#cad-queue-acc");
      root.CadMotion?.markOpen?.("queue");
      const mapper = root.CadIncidentMapper?.normalizeIncidentFromApi || ((t) => t);
      const mapped = (Array.isArray(rows) ? rows : []).map(mapper).filter(Boolean);
      root.eventBus.replaceIncidents(mapped);
      if (!mapped.some((i) => i.id === root.selectedIncidentId)) root.selectedIncidentId = mapped[0]?.id || null;
    } catch (err) {
      console.warn?.("[CadGeo] spatial fetchIncidents failed", err?.message || err);
    }
    return true;
  }

  async function applySpatialFilterAndRefresh() {
    const s = getLocationFilterState();
    const seq = ++s.requestSeq;
    const hasSubCity = Boolean(s.villageId || s.districtId);
    const hasLeft = Boolean(hasSubCity || s.regencyId || s.provinceId);
    if (!hasSubCity) { s.outerDistanceM = ""; s.boundaryRings = null; s.boundaryBbox = null; }
    let focusLocation = null;
    if (!hasLeft && !s.autoLocateEnabled) {
      _resetSpatialCoords(s);
    } else {
      const resolved = await resolveScopeCoords(s);
      if (seq !== s.requestSeq) return;
      s.isAutoLocating = false;
      if (!resolved && s.autoLocateEnabled) {
        s.autoLocateEnabled = false; s.radiusM = ""; s.centerLat = null; s.centerLng = null;
        root.showToast?.("Lokasi perangkat tidak tersedia saat ini.", "warning");
        root.render?.({});
        return;
      }
      if (resolved) focusLocation = _applyResolvedScope(s, resolved);
    }
    const keepGoing = await _refreshSpatialIncidents(s, seq);
    if (keepGoing) {
      root.render?.(focusLocation ? { focusLocation } : {});
      void root.CadBroadcastMessageBindings?.refreshBroadcastPreview?.();
    }
  }

  root.CadLocationSpatial = { getLocationFilterState, findRegionItem, getFetchParams: () => getFetchParams() || {}, applySpatialFilterAndRefresh };
  if (typeof module !== "undefined" && module.exports) module.exports = root.CadLocationSpatial;
})(typeof globalThis !== "undefined" ? globalThis : window);
