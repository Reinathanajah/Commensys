/** CAD Map Incident Marker Renderer (Flutter Map Page Parity, Zero Glow, No Popup). */
const _MAP_AVATAR_COLORS = ["#1D4ED8", "#0E295E", "#0369A1", "#0F766E", "#3730A3", "#1E40AF", "#0E7490", "#334155"];

function _markerEsc(value) {
  const fn = typeof escapeHtml === "function" ? escapeHtml : globalThis.CommensysSanitize?.escapeHtml;
  if (typeof fn === "function") return fn(value);
  return String(value ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;");
}

function _safeMarkerUrl(url, fallbackSvg) {
  const san = typeof sanitizeUrl === "function" ? sanitizeUrl : globalThis.CommensysSanitize?.sanitizeUrl;
  if (typeof san === "function") {
    const clean = san(url);
    return clean && clean !== "#" ? clean : fallbackSvg;
  }
  const s = String(url ?? "").trim();
  return /^(https?:|data:image\/(png|jpeg|webp|gif|svg\+xml);|\/api\/media\/)/i.test(s) ? s : fallbackSvg;
}

function resolveMapPageMarkerColor(inc) {
  const st = String(inc?.status || "").trim().toLowerCase();
  if (st === "resolved" || st === "closed") return "#14532D";
  const u = String(inc?.urgency || "").trim().toUpperCase();
  if (u === "P1" || u === "EMERGENCY" || u === "CRITICAL") return "#DC2626";
  if (u === "P2" || u === "URGENT" || u === "MODERATE" || u === "HIGH") return "#C94A0A";
  if (u === "P3" || u === "NORMAL" || u === "MEDIUM") return "#16A34A";
  return "#64748B";
}

function _avatarFallbackSvg(inc) {
  const key = String(inc?.reporterName || inc?.id || "commensys").trim().replace(/^@+/, "").toLowerCase() || "commensys";
  let sum = 0;
  for (let i = 0; i < key.length; i += 1) sum += key.charCodeAt(i);
  const bg = encodeURIComponent(_MAP_AVATAR_COLORS[sum % _MAP_AVATAR_COLORS.length]);
  return `data:image/svg+xml;utf8,<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><rect width="24" height="24" fill="${bg}"/><circle cx="12" cy="9" r="4" fill="%23ffffff"/><path d="M5 20a7 7 0 0 1 14 0Z" fill="%23ffffff"/></svg>`;
}

function createMarkerIcon(inc, isSelected) {
  const markerColor = resolveMapPageMarkerColor(inc);
  const fallbackSvg = _avatarFallbackSvg(inc);
  const safeImgSrc = _markerEsc(_safeMarkerUrl(inc?.reporterAvatar, fallbackSvg));
  const safeAlt = _markerEsc(inc?.reporterName || "Pelapor");
  const ringStyle = isSelected ? "outline:2px solid #102A54;outline-offset:1px;" : "";
  const alertSvg = '<svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="#ffffff" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3Z"/><path d="M12 9v4"/><path d="M12 17h.01"/></svg>';

  return L.divIcon({
    className: `admin-user-pin pin-urgency-${_markerEsc((inc?.urgency || "p4").toLowerCase())}`,
    html: `
      <div style="position:relative;width:48px;height:48px;display:flex;align-items:center;justify-content:center;cursor:pointer;filter:none;box-shadow:none;">
        <div style="width:38px;height:38px;border-radius:50%;background-color:${markerColor};border:2px solid #ffffff;box-shadow:none;filter:none;display:flex;align-items:center;justify-content:center;${ringStyle}">
          ${alertSvg}
        </div>
        <div style="position:absolute;right:1px;bottom:1px;width:18px;height:18px;border-radius:50%;overflow:hidden;border:1.5px solid #ffffff;background:#0e295e;box-shadow:none;filter:none;">
          <img class="cad-pin-avatar" decoding="async" src="${safeImgSrc}" alt="${safeAlt}" style="width:100%;height:100%;object-fit:cover;display:block;" />
        </div>
      </div>
    `,
    iconSize: [48, 48],
    iconAnchor: [24, 24],
  });
}

function renderSingleMarker(layer, inc, isSelected, onSelect) {
  const icon = createMarkerIcon(inc, isSelected);
  const fallbackSvg = _avatarFallbackSvg(inc);
  const marker = L.marker([inc.lat, inc.lng], { icon, riseOnHover: true }).addTo(layer);
  marker.on?.("add", () => {
    const img = marker.getElement?.()?.querySelector?.("img.cad-pin-avatar");
    img?.addEventListener?.("error", () => { img.src = fallbackSvg; }, { once: true });
  });
  marker.on("click", onSelect);
}

function computeMarkerBatchSignature(incidents, selectedId) {
  const list = Array.isArray(incidents) ? incidents : [];
  let sig = `${list.length}|${selectedId || ""}`;
  for (let i = 0; i < list.length; i += 1) {
    const x = list[i];
    if (x) sig += `;${x.id || ""}:${x.status || ""}:${x.urgency || ""}:${x.clusterId || ""}:${x.lat},${x.lng}`;
  }
  return sig;
}

function renderMarkersChunked(layer, incidents, selectedId, onSelectFor) {
  if (!layer) return;
  const items = Array.isArray(incidents) ? incidents : [];
  if (layer.__cadMarkerTimer) { clearTimeout(layer.__cadMarkerTimer); layer.__cadMarkerTimer = null; }
  const jobId = (layer.__cadMarkerJobId || 0) + 1;
  layer.__cadMarkerJobId = jobId;
  if (items.length <= 28 || typeof setTimeout !== "function") {
    for (const inc of items) renderSingleMarker(layer, inc, inc.id === selectedId, onSelectFor(inc));
    return;
  }
  const ordered = [];
  for (const inc of items) if (inc?.id === selectedId) ordered.push(inc);
  for (const inc of items) if (inc?.id !== selectedId) ordered.push(inc);
  const immediateCount = 24;
  for (let i = 0; i < Math.min(immediateCount, ordered.length); i += 1) {
    renderSingleMarker(layer, ordered[i], ordered[i].id === selectedId, onSelectFor(ordered[i]));
  }
  let idx = immediateCount;
  const pump = () => {
    if (layer.__cadMarkerJobId !== jobId) return;
    const end = Math.min(idx + 25, ordered.length);
    for (; idx < end; idx += 1) {
      const inc = ordered[idx];
      renderSingleMarker(layer, inc, inc.id === selectedId, onSelectFor(inc));
    }
    if (idx < ordered.length) layer.__cadMarkerTimer = setTimeout(pump, 16);
  };
  if (idx < ordered.length) layer.__cadMarkerTimer = setTimeout(pump, 16);
}

let _lastSyncedMarkerSig = "";

function selectIncidentFromPin(inc) {
  selectedIncidentId = inc.id;
  expandedTicketIds.add(inc.id);
  render({ panToSelected: true });
  setTimeout(() => {
    document.querySelector(`.ticket-card[data-id="${inc.id}"]`)?.scrollIntoView({ behavior: "smooth", block: "nearest" });
  }, 50);
}

function syncAdminMarkerAndClusterLayers(mLayer, cLayer, incidents, selected) {
  if (!mLayer || !cLayer) return;
  const sig = computeMarkerBatchSignature(incidents, selected?.id);
  if (sig === _lastSyncedMarkerSig) return;
  _lastSyncedMarkerSig = sig;
  mLayer.clearLayers();
  cLayer.clearLayers();
  if (typeof renderClusterBoundary === "function") renderClusterBoundary(cLayer, incidents);
  renderMarkersChunked(mLayer, incidents, selected?.id, (inc) => () => selectIncidentFromPin(inc));
}

if (typeof window !== "undefined") {
  window.resolveMapPageMarkerColor = resolveMapPageMarkerColor;
  window.createMarkerIcon = createMarkerIcon;
  window.renderSingleMarker = renderSingleMarker;
  window.computeMarkerBatchSignature = computeMarkerBatchSignature;
  window.renderMarkersChunked = renderMarkersChunked;
  window.syncAdminMarkerAndClusterLayers = syncAdminMarkerAndClusterLayers;
}
