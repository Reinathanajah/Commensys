/** CAD Command Center Geospatial Map Orchestrator & Queue Selection Bindings. */
function updateAdminMapMarkers(incidents, selected) {
  if (!markersLayer || !clusterLayer) return;
  if (typeof syncAdminMarkerAndClusterLayers === "function") {
    syncAdminMarkerAndClusterLayers(markersLayer, clusterLayer, incidents, selected);
  } else {
    markersLayer.clearLayers();
    clusterLayer.clearLayers();
    renderClusterBoundary(clusterLayer, incidents);
    for (const inc of incidents) renderSingleMarker(markersLayer, inc, Boolean(selected && selected.id === inc.id), () => { });
  }
  updateCartesianAxes(selected);
  if (typeof renderLocationRadiusOverlay === "function" && typeof spatialFilterLayer !== "undefined" && spatialFilterLayer) {
    renderLocationRadiusOverlay(spatialFilterLayer, typeof cadLocationFilter !== "undefined" ? cadLocationFilter : null);
  }
  if (typeof syncCadResponderOverlay === "function") syncCadResponderOverlay(selected);
}

function _scheduleAdminMapResize(map) {
  if (!map || typeof map.invalidateSize !== "function") return;
  const run = () => { if (adminMap === map) map.invalidateSize({ pan: false }); };
  if (typeof requestAnimationFrame === "function") requestAnimationFrame(run);
  else run();
}

function initAdminMap(incidents, selected) {
  const mapEl = document.getElementById("admin-leaflet-map");
  if (!mapEl) return;

  const paint = () => {
    updateAdminMapMarkers(incidents, selected);
    if (typeof syncCadResponderOverlay === "function") syncCadResponderOverlay(selected);
    if (selected && adminMap) adminMap.panTo([selected.lat, selected.lng]);
  };
  if (!adminMap) {
    const focus = typeof resolveMapFocusCenter === "function" ? resolveMapFocusCenter(selected, incidents) : [-6.2, 106.82];
    adminMap = L.map(mapEl, { zoomControl: false, attributionControl: false }).setView(focus, 15);
    const primaryTiles = L.tileLayer("https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 19,
      referrerPolicy: "strict-origin-when-cross-origin",
      attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors',
    }).addTo(adminMap);
    let fallbackTilesAdded = false;
    primaryTiles.on?.("tileerror", () => {
      if (fallbackTilesAdded || !adminMap) return;
      fallbackTilesAdded = true;
      L.tileLayer("https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}{r}.png", {
        subdomains: "abcd",
        maxZoom: 19,
        referrerPolicy: "strict-origin-when-cross-origin",
        attribution: "&copy; OpenStreetMap &copy; CARTO",
      }).addTo(adminMap);
    });
    markersLayer = L.layerGroup().addTo(adminMap);
    clusterLayer = L.layerGroup().addTo(adminMap);
    cartesianLayer = L.layerGroup().addTo(adminMap);
    routeLayer = L.layerGroup().addTo(adminMap);
    spatialFilterLayer = L.layerGroup().addTo(adminMap);
    attachAdminMapControls(adminMap, selected, incidents);
    if (typeof initCadMapRouting === "function") initCadMapRouting(adminMap);
    if (typeof ResizeObserver === "function") new ResizeObserver(() => _scheduleAdminMapResize(adminMap)).observe(mapEl);
    if (typeof setTimeout === "function") { setTimeout(paint, 0); return; }
  }
  if (Array.isArray(incidents) && incidents.length > 28 && typeof setTimeout === "function") setTimeout(paint, 16);
  else paint();
  _scheduleAdminMapResize(adminMap);
}

function _clearClosedTicketInlineState(tid) {
  if (typeof reporterProfileTicketIds !== "undefined") reporterProfileTicketIds.delete(tid);
  if (typeof reporterProfileDeleteState !== "undefined") reporterProfileDeleteState.delete(tid);
  if (typeof selectedTicketVolunteerMap !== "undefined") selectedTicketVolunteerMap.delete(tid);
  if (typeof editingLevelTicketIds !== "undefined") editingLevelTicketIds.delete(tid);
  if (typeof editingStatusTicketIds !== "undefined") editingStatusTicketIds.delete(tid);
  if (typeof editingDbscanTicketIds !== "undefined") editingDbscanTicketIds.delete(tid);
  if (typeof editingPurgeTicketIds !== "undefined") editingPurgeTicketIds.delete(tid);
  if (typeof window !== "undefined") {
    window.__cadProfileSlideDir?.delete?.(tid);
    window.__cadVolSlideDir?.delete?.(tid);
  }
}

function focusIncidentOnMap(id) {
  const inc = typeof eventBus !== "undefined" ? eventBus.getIncident?.(id) : null;
  if (!inc) return;
  if (activeCartesianIncidentId && activeCartesianIncidentId !== id) activeCartesianIncidentId = null;
  selectedIncidentId = id;
  if (typeof expandedTicketIds !== "undefined") {
    const wasOpen = expandedTicketIds.has(id);
    for (const other of [...expandedTicketIds]) {
      if (other !== id) {
        expandedTicketIds.delete(other);
        _clearClosedTicketInlineState(other);
      }
    }
    if (!wasOpen) window.CadMotion?.markOpen?.(`ticket:${id}`);
    expandedTicketIds.add(id);
  }
  if (typeof render === "function") render({ panToSelected: false });
  window.CadTicketVolunteersBindings?.refreshTicketParticipants?.(id, { force: false });
  const lat = Number(inc.lat);
  const lng = Number(inc.lng);
  if (adminMap && Number.isFinite(lat) && Number.isFinite(lng)) {
    adminMap.dragging?.enable?.();
    adminMap.scrollWheelZoom?.enable?.();
    adminMap.invalidateSize?.({ pan: false });
    if (typeof adminMap.flyTo === "function") {
      adminMap.flyTo([lat, lng], Math.max(Number(adminMap.getZoom?.() || 15), 16), { duration: 0.5 });
    } else if (typeof adminMap.panTo === "function") {
      adminMap.panTo([lat, lng], { animate: true });
    }
  }
  const mapEl = typeof document !== "undefined" ? document.getElementById("admin-leaflet-map") : null;
  mapEl?.scrollIntoView?.({ behavior: "smooth", block: "nearest" });
}

function bindQueueEvents() {
  const searchInput = document.getElementById("input-admin-search");
  if (searchInput) {
    searchInput.oninput = (e) => {
      searchQuery = e.target.value;
      const cursorPos = e.target.selectionStart;
      render();
      const restored = document.getElementById("input-admin-search");
      if (restored) { restored.focus(); restored.setSelectionRange(cursorPos, cursorPos); }
    };
  }
  const swapQueue = async (mutFn) => {
    await window.CadMotion?.collapseSelector?.("#cad-queue-acc");
    mutFn();
    window.CadMotion?.markOpen?.("queue");
    render();
  };
  const btnActive = document.getElementById("btn-filter-active");
  if (btnActive) btnActive.onclick = () => swapQueue(() => { activeStatusFilter = activeStatusFilter === "active" ? "all" : "active"; });
  const btnArchive = document.getElementById("btn-filter-archive");
  if (btnArchive) btnArchive.onclick = () => swapQueue(() => { activeStatusFilter = activeStatusFilter === "archive" ? "all" : "archive"; });
  const selectLevel = document.getElementById("select-level-filter");
  if (selectLevel) selectLevel.onchange = (e) => swapQueue(() => { activeLevelFilter = e.target.value; });

  const _unrotateHeaderChevron = (tid) => {
    const hdr = document.querySelector?.(`.ticket-toggle-header[data-toggle-id="${tid}"] svg`);
    hdr?.classList?.remove?.("rotate-90");
  };

  const _toggleTicketCard = async (id) => {
    selectedIncidentId = id;
    if (expandedTicketIds.has(id)) {
      _unrotateHeaderChevron(id);
      await window.CadMotion?.collapseSelector?.(`[data-acc-key="ticket:${id}"]`);
      expandedTicketIds.delete(id);
      _clearClosedTicketInlineState(id);
    } else {
      const others = [...expandedTicketIds].filter((other) => other !== id);
      if (others.length) {
        for (const other of others) _unrotateHeaderChevron(other);
        await Promise.all(others.map((other) => window.CadMotion?.collapseSelector?.(`[data-acc-key="ticket:${other}"]`)));
        for (const other of others) {
          expandedTicketIds.delete(other);
          _clearClosedTicketInlineState(other);
        }
      }
      window.CadMotion?.markOpen?.(`ticket:${id}`);
      expandedTicketIds.add(id);
    }
    render({ panToSelected: true });
    if (expandedTicketIds.has(id)) {
      window.CadTicketVolunteersBindings?.refreshTicketParticipants?.(id, { force: false });
    }
  };

  for (const h of document.querySelectorAll(".ticket-toggle-header")) {
    h.onclick = async () => {
      const id = h.getAttribute("data-toggle-id");
      if (!id) return;
      if (window.CadMotion?.withKeyLock) {
        await window.CadMotion.withKeyLock("ticket-acc", () => _toggleTicketCard(id));
      } else {
        await _toggleTicketCard(id);
      }
    };
  }
  for (const btn of document.querySelectorAll(".btn-locate-incident-map")) {
    btn.onclick = (e) => {
      e.stopPropagation();
      const id = btn.getAttribute("data-id");
      if (id) focusIncidentOnMap(id);
    };
  }
}

if (typeof window !== "undefined") {
  window.updateAdminMapMarkers = updateAdminMapMarkers;
  window.initAdminMap = initAdminMap;
  window.bindQueueEvents = bindQueueEvents;
  window.focusIncidentOnMap = focusIncidentOnMap;
}
