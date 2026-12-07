/** CAD Map Floating Controls (Active Incident Recenter Pin). */
function resolveMapFocusCenter(selected, incidents) {
  if (selected && Number.isFinite(Number(selected.lat)) && Number.isFinite(Number(selected.lng))) {
    return [Number(selected.lat), Number(selected.lng)];
  }
  const active = Array.isArray(incidents)
    ? incidents.filter((i) => i && i.status !== "resolved" && Number.isFinite(Number(i.lat)) && Number.isFinite(Number(i.lng)))
    : [];
  if (active.length > 0) {
    const lat = active.reduce((s, i) => s + Number(i.lat), 0) / active.length;
    const lng = active.reduce((s, i) => s + Number(i.lng), 0) / active.length;
    return [lat, lng];
  }
  return [-6.2, 106.82];
}

function attachAdminMapControls(mapInstance, selected, incidents = null) {
  const recenterControl = L.control({ position: "topright" });
  recenterControl.onAdd = () => {
    const btn = L.DomUtil.create("button", "btn-recenter-ui");
    btn.type = "button";
    Object.assign(btn.style, {
      backgroundColor: "transparent", color: "#000000", border: "none",
      padding: "4px", boxShadow: "none", cursor: "pointer",
      display: "flex", alignItems: "center", justifyContent: "center",
    });
    btn.title = "Pusatkan pandangan peta ke insiden aktif";
    btn.setAttribute("aria-label", "Pusatkan Peta");
    btn.innerHTML = typeof iconSvg === "function"
      ? iconSvg("MapPinFilled", "cad-map-pin-icon")
      : '<svg class="cad-map-pin-icon" style="width:28px;height:28px;color:#000000;" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M12 2a7 7 0 0 0-7 7c0 5.25 7 13 7 13s7-7.75 7-13a7 7 0 0 0-7-7zm0 9.5a2.5 2.5 0 1 1 0-5 2.5 2.5 0 0 1 0 5z"/></svg>';
    L.DomEvent.disableClickPropagation(btn);
    btn.onclick = (e) => {
      e.stopPropagation();
      const activeSel = typeof eventBus !== "undefined" && typeof selectedIncidentId !== "undefined" && selectedIncidentId
        ? eventBus.getIncident?.(selectedIncidentId) || selected
        : selected;
      const activeList = typeof eventBus !== "undefined" ? eventBus.getIncidents?.() || incidents : incidents;
      const target = resolveMapFocusCenter(activeSel, activeList);
      mapInstance.flyTo(target, 15, { duration: 0.5 });
    };
    return btn;
  };
  recenterControl.addTo(mapInstance);
}

function focusLocationOnMap(loc) {
  const lat = Number(loc?.lat), lng = Number(loc?.lng);
  if (!adminMap || !Number.isFinite(lat) || !Number.isFinite(lng)) return;
  adminMap.dragging?.enable?.();
  adminMap.scrollWheelZoom?.enable?.();
  adminMap.invalidateSize?.({ pan: false });
  const r = Number(loc?.radiusM) || 0;
  if (Array.isArray(loc?.bbox) && loc.bbox.length === 4 && typeof adminMap.fitBounds === "function") {
    const [minLa, minLn, maxLa, maxLn] = loc.bbox.map(Number);
    const padLat = r / 111320, padLng = r / (111320 * Math.max(0.2, Math.cos((lat * Math.PI) / 180)));
    adminMap.fitBounds([[minLa - padLat, minLn - padLng], [maxLa + padLat, maxLn + padLng]], { padding: [32, 32], maxZoom: Number(loc?.zoom) || 14, animate: true });
    return;
  }
  if (r > 0 && typeof L?.latLng === "function" && typeof adminMap.fitBounds === "function") {
    const dLat = r / 111320, dLng = r / (111320 * Math.max(0.2, Math.cos((lat * Math.PI) / 180)));
    adminMap.fitBounds([[lat - dLat, lng - dLng], [lat + dLat, lng + dLng]], { padding: [36, 36], maxZoom: Number(loc?.zoom) || 14, animate: true });
    return;
  }
  const zoom = Number(loc?.zoom) || 12;
  if (typeof adminMap.flyTo === "function") adminMap.flyTo([lat, lng], zoom, { duration: 0.55 });
  else adminMap.setView?.([lat, lng], zoom);
}

if (typeof window !== "undefined") {
  window.resolveMapFocusCenter = resolveMapFocusCenter;
  window.attachAdminMapControls = attachAdminMapControls;
  window.focusLocationOnMap = focusLocationOnMap;
}
