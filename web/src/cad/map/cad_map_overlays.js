/** CAD Map DBSCAN Cluster Boundary & Cartesian Coordinate Axes Overlays. */
function _pairDistanceM(a, b) {
  const rad = Math.PI / 180;
  const dLat = (b.lat - a.lat) * rad, dLng = (b.lng - a.lng) * rad;
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin(dLng / 2) ** 2;
  return 6371000 * 2 * Math.asin(Math.min(1, Math.sqrt(h)));
}

function renderClusterBoundary(layer, incidents) {
  const groups = new Map();
  for (const inc of incidents || []) {
    if (!inc.clusterId) continue;
    if (!groups.has(inc.clusterId)) groups.set(inc.clusterId, []);
    groups.get(inc.clusterId).push(inc);
  }
  const esc = typeof escapeHtml === "function" ? escapeHtml : (v) => String(v ?? "");
  for (const [clusterId, members] of groups.entries()) {
    if (members.length < 2) continue;
    const meta = members.find((m) => m.clusterMeta)?.clusterMeta || {};
    const centerLat = meta.center_lat ?? members.reduce((s, i) => s + i.lat, 0) / members.length;
    const centerLng = meta.center_lng ?? members.reduce((s, i) => s + i.lng, 0) / members.length;
    let maxDist = 0;
    for (const m of members) {
      if (Number.isFinite(m.lat) && Number.isFinite(m.lng)) {
        maxDist = Math.max(maxDist, _pairDistanceM({ lat: centerLat, lng: centerLng }, m));
      }
    }
    const dynamicRadius = maxDist > 0 ? Math.max(60, Math.round(maxDist + 25)) : 150;
    const radiusM = Number(meta.eps_meters ?? meta.eps_m) || Number(meta.max_distance_m) || dynamicRadius;
    L.circle([centerLat, centerLng], {
      radius: radiusM,
      color: "#64748b",
      weight: 1.5,
      dashArray: "4, 4",
      fillColor: "#64748b",
      fillOpacity: 0.14,
    })
      .addTo(layer)
      .bindPopup(`<div class="p-1 text-xs text-gray-900 font-logo">Klaster DBSCAN #${esc(clusterId)} (${members.length} Laporan, &epsilon;=${radiusM}m)</div>`);
  }
}

function updateCartesianAxes(selected) {
  if (!cartesianLayer) return;
  cartesianLayer.clearLayers();

  if (!activeCartesianIncidentId || !selected || selected.id !== activeCartesianIncidentId) {
    if (adminMap) {
      adminMap.dragging.enable();
      adminMap.scrollWheelZoom.enable();
      adminMap.doubleClickZoom.enable();
      adminMap.touchZoom.enable();
    }
    return;
  }

  const lat = selected.lat;
  const lng = selected.lng;
  const lineStyle = { color: "#081220", weight: 1.5, dashArray: "6, 6", opacity: 0.85, interactive: true };

  L.polyline([[lat, -180], [lat, 180]], lineStyle)
    .addTo(cartesianLayer)
    .bindTooltip(`<div style="font-family: ui-monospace, monospace; font-size: 11px; font-weight: 600; color: #081220;">Sumbu X: Lat ${lat.toFixed(4)}</div>`, { className: "classic-white-tooltip", sticky: true });

  L.polyline([[-90, lng], [90, lng]], lineStyle)
    .addTo(cartesianLayer)
    .bindTooltip(`<div style="font-family: ui-monospace, monospace; font-size: 11px; font-weight: 600; color: #081220;">Sumbu Y: Lng ${lng.toFixed(4)}</div>`, { className: "classic-white-tooltip", sticky: true });

  L.circleMarker([lat, lng], { radius: 6, color: "#081220", weight: 2, fillColor: "#ffffff", fillOpacity: 1, interactive: true })
    .addTo(cartesianLayer)
    .bindTooltip(
      `<div style="font-family: 'Inter', sans-serif; font-size: 12px; font-weight: 600; color: #081220; line-height: 1.3; white-space: nowrap;">
        <div style="color: #64748b; font-size: 10px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.05em; margin-bottom: 2px;">Koordinat Kartesius</div>
        <div style="font-family: ui-monospace, monospace; font-size: 12px; font-weight: 700; color: #081220;">${lat.toFixed(4)}, ${lng.toFixed(4)}</div>
      </div>`,
      { direction: "top", offset: [0, -10], className: "classic-white-tooltip" },
    );

  if (adminMap) {
    adminMap.dragging.disable();
    adminMap.scrollWheelZoom.disable();
    adminMap.doubleClickZoom.disable();
    adminMap.touchZoom.disable();
  }
}

function _renderResponderEntry(r) {
  if (Array.isArray(r.points) && r.points.length >= 2) {
    L.polyline(r.points, { color: "#0284c7", weight: 4, opacity: 0.85 }).addTo(routeLayer);
  }
  if (!Number.isFinite(r.latitude) || !Number.isFinite(r.longitude)) return;
  const rawName = r.responder_name || "Relawan";
  const label = typeof escapeHtml === "function" ? escapeHtml(rawName) : rawName;
  L.circleMarker([r.latitude, r.longitude], { radius: 7, color: "#ffffff", weight: 2, fillColor: "#0284c7", fillOpacity: 1 })
    .addTo(routeLayer)
    .bindTooltip(`${label}${r.arrived ? " (Tiba)" : ""}`, { direction: "top" });
}

async function syncCadResponderOverlay(selected) {
  if (!routeLayer) return;
  routeLayer.clearLayers();
  if (!selected || String(selected.status || "").toLowerCase() !== "accepted" || !window.ApiBridge?.fetchResponderLocation) return;
  try {
    const snap = await window.ApiBridge.fetchResponderLocation(selected.id);
    const list = Array.isArray(snap?.responders) && snap.responders.length ? snap.responders : (snap?.assigned ? [snap] : []);
    for (const r of list) _renderResponderEntry(r);
    if (typeof syncCadRouteOverlay === "function") syncCadRouteOverlay(selected, list[0] || null);
  } catch (err) {
    console.warn?.("[CadMap] responder overlay sync failed", err?.message || err);
  }
}

function _formatOverlayDistance(rad) {
  if (rad >= 1000) return `${(rad / 1000).toFixed(rad % 1000 === 0 ? 0 : 1)} km`;
  return `${Math.round(rad)} m`;
}

function _renderFilterPolygonRing(layer, rings, label, outerDistanceM, esc) {
  if (!rings.length || typeof L?.polygon !== "function") return;
  const outKm = Number(outerDistanceM) ? `${(Number(outerDistanceM) / 1000).toFixed(0)} km` : "";
  const polyTip = outKm ? `${esc(label)} <strong style="color:#dc2626;font-weight:700;">Jarak Terluar ${esc(outKm)}</strong>` : `${esc(label)}`;
  L.polygon(rings, { stroke: false, weight: 0, fillColor: "#dc2626", fillOpacity: 0.18 }).addTo(layer).bindTooltip(polyTip, { sticky: true });
}

function _renderFilterRadiusCircle(layer, lat, lng, label, filterState, hasRings, esc) {
  const rad = Number(filterState?.outerDistanceM) || Number(filterState?.radiusM) || (!hasRings ? Number(filterState?.effectiveRadiusM) || 0 : 0);
  if (rad <= 0 || rad > 500000) return;
  const km = _formatOverlayDistance(rad);
  const tagPrefix = filterState?.outerDistanceM ? "Jarak Terluar" : "Radius";
  const tag = `${esc(label)} <strong style="color:#dc2626;font-weight:700;">${tagPrefix} ${esc(km)}</strong>`;
  L.circle([lat, lng], { radius: rad, stroke: false, weight: 0, fillColor: "#2563eb", fillOpacity: hasRings ? 0.10 : 0.16 }).addTo(layer).bindTooltip(tag, { sticky: true });
}

function renderLocationRadiusOverlay(layer, filterState) {
  if (!layer) return;
  layer.clearLayers();
  const lat = Number(filterState?.centerLat), lng = Number(filterState?.centerLng);
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return;
  const esc = typeof escapeHtml === "function" ? escapeHtml : (v) => String(v ?? "");
  const label = esc(filterState?.resolvedLabel || "Pusat Filter Lokasi");
  const rings = Array.isArray(filterState?.boundaryRings) ? filterState.boundaryRings : [];
  _renderFilterPolygonRing(layer, rings, label, filterState?.outerDistanceM, esc);
  _renderFilterRadiusCircle(layer, lat, lng, label, filterState, rings.length > 0, esc);
  L.circleMarker([lat, lng], { radius: 4.5, color: "#ffffff", weight: 2, fillColor: "#0b1e3d", fillOpacity: 1 }).addTo(layer).bindTooltip(label, { direction: "top" });
}

if (typeof window !== "undefined") {
  window.renderClusterBoundary = renderClusterBoundary;
  window.updateCartesianAxes = updateCartesianAxes;
  window.syncCadResponderOverlay = syncCadResponderOverlay;
  window.renderLocationRadiusOverlay = renderLocationRadiusOverlay;
}
