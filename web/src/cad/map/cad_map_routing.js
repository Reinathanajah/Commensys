const ROUTE_COLORS = { driving: "#2563eb", motorcycle: "#ea580c", foot: "#059669" };
const ROUTE_LABELS = { driving: "Mobil", motorcycle: "Motor", foot: "Jalan Kaki" };
const ROUTE_MODES = ["driving", "motorcycle", "foot"];

const routeState = {
  map: null,
  layer: null,
  mode: "driving",
  customOrigin: null,
  responderOrigin: null,
  pickMode: false,
  selectedIncident: null,
  lastMeta: "",
  reqSeq: 0,
  cache: new Map(),
};

const _validCoord = (lat, lng) =>
  lat !== null && lat !== undefined && String(lat).trim() !== "" &&
  lng !== null && lng !== undefined && String(lng).trim() !== "" &&
  Number.isFinite(Number(lat)) && Number.isFinite(Number(lng)) &&
  Math.abs(Number(lat)) <= 90 && Math.abs(Number(lng)) <= 180;
const _q4 = (v) => Number(v).toFixed(4);
const _cacheKey = (origin, inc, mode) => `${inc?.id || "xy"}::${_q4(origin.lat)},${_q4(origin.lng)}::${_q4(inc.lat)},${_q4(inc.lng)}::${mode}`;

function buildRouteModeBarHtml(mode, pickMode, summaryText, stepsHtml) {
  const mkBtn = (k) => `<button type="button" class="cad-route-mode-btn${mode === k ? " is-active" : ""}" data-route-mode="${k}">${ROUTE_LABELS[k]}</button>`;
  const pickBtn = `<button type="button" class="cad-route-pick-btn${pickMode ? " is-picking" : ""}" data-route-pick="1">${pickMode ? "Klik Peta..." : "Set Asal"}</button>`;
  const clrBtn = routeState.customOrigin ? `<button type="button" class="cad-route-clear-btn" data-route-clear="1" title="Reset titik asal">&times;</button>` : "";
  const meta = summaryText ? `<div class="cad-route-summary">${summaryText}</div>` : "";
  const body = stepsHtml ? `<div class="cad-route-steps">${stepsHtml}</div>` : "";
  return `<div class="cad-route-hud"><div class="cad-route-controls">${mkBtn("driving")}${mkBtn("motorcycle")}${mkBtn("foot")}${pickBtn}${clrBtn}</div>${meta}${body}</div>`;
}

function formatCadRouteMeta(res, mode) {
  const label = res?.live_traffic_source === "osrm+tomtom" ? "OSRM + TomTom Live" : (res?.source === "osrm" ? "OSRM Indonesia" : (res?.estimate_only ? "Estimasi" : res?.source || "OSRM"));
  const delayMin = Math.round(Number(res?.traffic_delay_s || 0) / 60);
  const delayNote = delayMin > 0 ? ` (+${delayMin} mnt macet)` : "";
  return `${res?.route_summary || "-"} · ${ROUTE_LABELS[mode] || mode} (${label}${delayNote})`;
}

function _renderHud(summaryText = "", stepsHtml = "") {
  routeState.lastMeta = summaryText || "";
  const host = typeof document !== "undefined" ? document.getElementById("cad-route-hud-root") : null;
  if (host) host.innerHTML = summaryText || stepsHtml ? buildRouteModeBarHtml(routeState.mode, routeState.pickMode, summaryText, stepsHtml) : "";
}

function _resolveActiveOrigin() {
  if (routeState.customOrigin && _validCoord(routeState.customOrigin.lat, routeState.customOrigin.lng)) return { ...routeState.customOrigin, label: "Asal Pilihan Admin" };
  if (routeState.responderOrigin && _validCoord(routeState.responderOrigin.lat, routeState.responderOrigin.lng)) return routeState.responderOrigin;
  return null;
}

function drawRoutesOnLayer(layer, data, mode, origin) {
  if (!layer || typeof L === "undefined") return;
  layer.clearLayers();
  if (origin) L.circleMarker([origin.lat, origin.lng], { radius: 7, color: "#ffffff", weight: 2, fillColor: ROUTE_COLORS[mode] || "#2563eb", fillOpacity: 1 }).addTo(layer).bindTooltip(origin.label || "Asal Rute", { direction: "top" });
  const routes = Array.isArray(data?.routes) && data.routes.length ? [...data.routes] : (Array.isArray(data?.points) && data.points.length >= 2 ? [{ index: 0, points: data.points, distance_m: data.distance_m, eta_s: data.eta_s }] : []);
  for (let i = routes.length - 1; i >= 1; i -= 1) {
    if (routes[i]?.points?.length >= 2) L.polyline(routes[i].points, { color: "#64748b", weight: 4, opacity: 0.58, dashArray: "6, 8" }).addTo(layer);
  }
  if (routes[0]?.points?.length >= 2) {
    const isEst = Boolean(data?.estimate_only);
    const opts = isEst ? { color: ROUTE_COLORS[mode] || "#2563eb", weight: 4, opacity: 0.75, dashArray: "8, 8" } : { color: ROUTE_COLORS[mode] || "#2563eb", weight: 5, opacity: 0.92 };
    L.polyline(routes[0].points, opts).addTo(layer);
  }
}

function _applyCachedRoute(res, origin, mode) {
  drawRoutesOnLayer(routeState.layer, res, mode, origin);
  const steps = (Array.isArray(res?.steps) ? res.steps : []).slice(0, 4).map((s) => {
    const name = typeof escapeHtml === "function" ? escapeHtml(s.name || "Jalan tanpa nama") : (s.name || "Jalan");
    const dist = Number(s.distance_m) >= 1000 ? `${(Number(s.distance_m) / 1000).toFixed(1)} km` : `${Math.round(Number(s.distance_m) || 0)} m`;
    return `<div class="cad-route-step-row"><span>${name}</span><span>${dist}</span></div>`;
  }).join("");
  _renderHud(formatCadRouteMeta(res, mode), steps);
}

function setCadRouteMode(mode) {
  if (!ROUTE_MODES.includes(mode) || routeState.mode === mode) return;
  routeState.mode = mode;
  const inc = routeState.selectedIncident, origin = _resolveActiveOrigin();
  const cached = inc && origin ? routeState.cache.get(_cacheKey(origin, inc, mode)) : null;
  if (cached) { _applyCachedRoute(cached, origin, mode); return; }
  refreshCadRoutePreview();
}

async function prefetchAllCadModes(origin, inc) {
  if (!window.ApiBridge?.fetchRoutes || !origin || !inc) return {};
  const transient = {};
  await Promise.all(ROUTE_MODES.map(async (mode) => {
    const key = _cacheKey(origin, inc, mode);
    if (routeState.cache.has(key)) return;
    try {
      const res = await window.ApiBridge.fetchRoutes(origin.lat, origin.lng, inc.lat, inc.lng, mode);
      if (res && !res.estimate_only) routeState.cache.set(key, res);
      else if (res) transient[mode] = res;
    } catch (err) { /* Keep other modes responsive */ console.warn?.("[CADRouting] Mode fetch error:", mode, err?.message || err); }
  }));
  return transient;
}

async function refreshCadRoutePreview() {
  const inc = routeState.selectedIncident, origin = _resolveActiveOrigin();
  if (!inc || !_validCoord(inc.lat, inc.lng)) { routeState.layer?.clearLayers?.(); _renderHud("", ""); return; }
  if (!origin) { routeState.layer?.clearLayers?.(); _renderHud("", ""); return; }
  if (!window.ApiBridge?.fetchRoutes) return;
  const cached = routeState.cache.get(_cacheKey(origin, inc, routeState.mode));
  if (cached) { _applyCachedRoute(cached, origin, routeState.mode); prefetchAllCadModes(origin, inc); return; }
  const seq = ++routeState.reqSeq;
  try {
    const transient = await prefetchAllCadModes(origin, inc);
    if (seq !== routeState.reqSeq) return;
    const hit = routeState.cache.get(_cacheKey(origin, inc, routeState.mode)) || transient?.[routeState.mode];
    if (hit) _applyCachedRoute(hit, origin, routeState.mode);
  } catch (err) {
    console.warn?.("[CADRouting] Preview refresh error:", err?.message || err);
    if (seq === routeState.reqSeq) _renderHud("", "");
  }
}

function initCadMapRouting(map) {
  if (!map || typeof L === "undefined" || routeState.map === map) return;
  routeState.map = map;
  routeState.layer = L.layerGroup().addTo(map);
  map.on("click", () => {});
  _renderHud();
}

function syncCadRouteOverlay(selected, responderSnap = null) {
  routeState.selectedIncident = selected || null;
  if (responderSnap && _validCoord(responderSnap.latitude, responderSnap.longitude)) {
    routeState.responderOrigin = { lat: responderSnap.latitude, lng: responderSnap.longitude, label: responderSnap.responder_name || "Relawan Aktif" };
  } else if (!selected || String(selected.status || "").toLowerCase() !== "accepted") {
    routeState.responderOrigin = null;
  }
  return refreshCadRoutePreview();
}

if (typeof window !== "undefined") {
  Object.assign(window, { initCadMapRouting, syncCadRouteOverlay, setCadRouteMode, prefetchAllCadModes, buildRouteModeBarHtml, formatCadRouteMeta, drawRoutesOnLayer, routeState });
}