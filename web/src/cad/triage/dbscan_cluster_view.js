/**
 * Dynamic Spatio-Temporal DBSCAN Cluster Explanation & Controls (< 85 LOC).
 */
(function (root) {
  function esc(val) {
    return typeof root.escapeHtml === "function" ? root.escapeHtml(val) : String(val ?? "");
  }

  function formatId(id) {
    return typeof root.formatTicketId === "function" ? root.formatTicketId(id) : esc(id);
  }

  function haversineM(a, b) {
    const rad = Math.PI / 180;
    const dLat = (b.lat - a.lat) * rad, dLng = (b.lng - a.lng) * rad;
    const h = Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin(dLng / 2) ** 2;
    return 6371000 * 2 * Math.asin(Math.min(1, Math.sqrt(h)));
  }

  function computePeerSpread(inc, peers) {
    const members = [inc, ...peers];
    let maxD = null, spanMin = null;
    const coords = members.filter((m) => Number.isFinite(m.lat) && Number.isFinite(m.lng));
    if (coords.length >= 2) {
      maxD = 0;
      for (let i = 0; i < coords.length; i += 1) {
        for (let j = i + 1; j < coords.length; j += 1) maxD = Math.max(maxD, haversineM(coords[i], coords[j]));
      }
    }
    const times = members.map((m) => Date.parse(m.createdAt || "")).filter(Number.isFinite);
    if (times.length >= 2) spanMin = (Math.max(...times) - Math.min(...times)) / 60000;
    return { maxD, spanMin };
  }

  function _sortClusterPeers(inc, allIncidents, orderedIds) {
    return (allIncidents || [])
      .filter((i) => i.clusterId === inc.clusterId && i.id !== inc.id)
      .sort((a, b) => {
        const ia = orderedIds.indexOf(a.id), ib = orderedIds.indexOf(b.id);
        if (ia !== -1 && ib !== -1) return ia - ib;
        return (Date.parse(a.createdAt || "") || 0) - (Date.parse(b.createdAt || "") || 0);
      });
  }

  function _resolveClusterMetrics(inc, peers, meta) {
    const { maxD, spanMin } = computePeerSpread(inc, peers);
    const eps = Number(meta.eps_meters ?? meta.eps_m) || 150;
    const winMin = Number(meta.window_minutes) || 30;
    const distVal = meta.max_distance_m != null ? Number(meta.max_distance_m) : maxD;
    const spanRaw = meta.time_span_minutes ?? meta.span_minutes ?? spanMin;
    const sortedAll = [inc, ...peers].sort((a, b) => (Date.parse(a.createdAt || "") || 0) - (Date.parse(b.createdAt || "") || 0));
    return {
      eps,
      winMin,
      dist: distVal != null ? `~${Math.round(distVal)}m` : `<= ${eps}m`,
      span: spanRaw != null ? `${Number(spanRaw).toFixed(1)} menit` : `<= ${winMin}m`,
      primaryId: meta.primary_incident_id || sortedAll[0]?.id || inc.id,
    };
  }

  function getDbscanExplanation(inc, allIncidents) {
    if (!inc || !inc.clusterId) return "";
    const meta = inc.clusterMeta || {};
    const orderedIds = Array.isArray(meta.ordered_peer_ids) ? meta.ordered_peer_ids : [];
    const peers = _sortClusterPeers(inc, allIncidents, orderedIds);
    const { eps, winMin, dist, span, primaryId } = _resolveClusterMetrics(inc, peers, meta);
    const prioNote = ` Prioritas duplikasi (publish terawal): <strong class="font-bold text-gray-950">${esc(formatId(primaryId))}</strong>.`;
    if (peers.length > 0) {
      const peerText = peers
        .map((p) => `<strong class="font-bold text-gray-950">${esc(formatId(p.id))}</strong> (${esc(p.locationName)})`)
        .join(" dan ");
      return `Tiket <strong class="font-bold text-gray-950">${esc(formatId(inc.id))}</strong> dan ${peerText} berada dalam klaster DBSCAN <strong class="font-bold text-gray-950">#${esc(inc.clusterId)}</strong> (kategori <strong class="font-bold text-gray-950">${esc(inc.category)}</strong>, rentang jarak <strong class="font-bold text-gray-950">${esc(dist)}</strong> &le; ${eps}m, selisih waktu <strong class="font-bold text-gray-950">${esc(span)}</strong> &le; ${winMin}m).${prioNote}`;
    }
    return `Tiket <strong class="font-bold text-gray-950">${esc(formatId(inc.id))}</strong> tergabung di klaster <strong class="font-bold text-gray-950">#${esc(inc.clusterId)}</strong> (${esc(inc.locationName)}, kategori <strong class="font-bold text-gray-950">${esc(inc.category)}</strong>, &epsilon;=${eps}m, &Delta;t=${winMin}m).${prioNote}`;
  }

  function renderInlineDbscanDropdown(inc, allIncidents) {
    const explanation = getDbscanExplanation(inc, allIncidents);
    const xIcon = typeof root.iconSvg === "function" ? root.iconSvg("X", "w-4 h-4 stroke-[1.5]") : "&times;";
    const okIcon = typeof root.iconSvg === "function" ? root.iconSvg("Check", "w-4 h-4 stroke-[1.5]") : "&#10003;";
    const accOpen = (typeof root.CadMotion?.initialOpenAttr === "function" && root.CadMotion.initialOpenAttr(`inline:dbscan:${inc.id}`, true)) || "true";
    return `
      <tr class="bg-white border-b border-gray-300">
        <td colspan="2" class="p-0 bg-white border-t border-gray-100 shadow-xs font-['Inter',sans-serif]">
          <div class="cad-acc" data-acc-key="inline:dbscan:${esc(inc.id)}" data-open="${accOpen}"><div class="cad-acc-inner p-3">
          <div class="space-y-2">
            <div class="text-center py-0.5"><h5 class="font-['Plus_Jakarta_Sans',sans-serif] font-bold text-gray-900 text-xs">Analisis DBSCAN</h5></div>
            <div class="border-t cad-navy-border my-1.5"></div>
            <p class="text-xs text-gray-800 leading-relaxed text-justify">${explanation}</p>
            <div class="flex items-center justify-between pt-1">
              <button type="button" class="btn-deduplicate-dbscan text-xs font-semibold text-red-600 underline hover:text-red-700 cursor-pointer bg-transparent border-0 p-0" data-id="${esc(inc.id)}">Deduplikasi</button>
              <div class="flex items-center gap-3">
                <button type="button" class="btn-cancel-edit-dbscan p-1 text-gray-900 hover:text-red-600 cursor-pointer" title="Tutup" data-id="${esc(inc.id)}">${xIcon}</button>
                <button type="button" class="btn-submit-edit-dbscan p-1 text-gray-900 hover:text-emerald-600 cursor-pointer" title="Pisahkan dari Klaster DBSCAN" data-id="${esc(inc.id)}">${okIcon}</button>
              </div>
            </div>
          </div>
          </div></div>
        </td>
      </tr>`;
  }

  const api = { getDbscanExplanation, renderInlineDbscanDropdown };
  root.DbscanClusterView = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);
