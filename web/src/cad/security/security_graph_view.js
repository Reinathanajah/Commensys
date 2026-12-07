/** Visualisasi SVG Graf Topologi Live User <-> Incident <-> Volunteer <-> Laya <-> Gateway (Bagian 8). */
(function (root) {
  const esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));

  const DEFAULT_GRAPH = {
    nodes: [
      { id: "user:reporter", kind: "user_reporter", label: "Reporter Client (:8080)", status: "online" },
      { id: "user:volunteer", kind: "user_volunteer", label: "Volunteer Surface (:8081)", status: "online" },
      { id: "incident:sample", kind: "incident", label: "Incident Queue / SOS", status: "acknowledged" },
      { id: "gateway:admin", kind: "gateway", label: "Admin Gateway (127.0.0.1:1880)", status: "active" },
      { id: "model:laya", kind: "laya_model", label: "Laya AI Triage Model", status: "offline" },
    ],
    edges: [
      { from: "user:reporter", to: "incident:sample", relation: "SUBMITTED" },
      { from: "incident:sample", to: "model:laya", relation: "TRIAGED_BY_LAYA" },
      { from: "user:volunteer", to: "gateway:admin", relation: "AUTHENTICATED_TO" },
      { from: "gateway:admin", to: "model:laya", relation: "CONTROLS_LAYA" },
    ],
    flows: { policy: { strict_admin_auth: false, remote_freeze: false, laya_enabled: true } },
  };

  function statusColor(status) {
    const s = String(status || "").toLowerCase();
    if (["healthy", "online", "verified", "active", "connected"].includes(s)) return { fill: "#064e3b", stroke: "#34d399", dot: "#34d399" };
    if (["protected", "admin"].includes(s)) return { fill: "#1e3a8a", stroke: "#60a5fa", dot: "#60a5fa" };
    if (["offline", "blocked", "critical", "frozen"].includes(s)) return { fill: "#7f1d1d", stroke: "#f87171", dot: "#f87171" };
    return { fill: "#451a03", stroke: "#fbbf24", dot: "#fbbf24" };
  }

  function layoutTopologyNodes(nodes) {
    const columns = { 0: [], 1: [], 2: [], 3: [] };
    for (const node of nodes) {
      const k = String(node.kind || "");
      if (k.startsWith("user_")) columns[0].push(node);
      else if (k === "incident" || k === "cluster") columns[1].push(node);
      else if (k === "gateway") columns[2].push(node);
      else columns[3].push(node);
    }
    const xCols = [16, 198, 380, 558];
    const positioned = [];
    for (let colIdx = 0; colIdx < 4; colIdx += 1) {
      columns[colIdx].forEach((node, idx) => {
        positioned.push({
          ...node,
          x: typeof node.x === "number" ? node.x : xCols[colIdx],
          y: typeof node.y === "number" ? node.y : 16 + idx * 58,
        });
      });
    }
    return { positioned, height: Math.max(240, ...Object.values(columns).map((c) => 30 + c.length * 60)) };
  }

  function _renderTopologyEdge(edge, idx, nodeById) {
    const src = nodeById.get(edge.from || edge.source);
    const dst = nodeById.get(edge.to || edge.target);
    if (!src || !dst) return "";
    const x1 = Number(src.x || 0) + 146;
    const y1 = Number(src.y || 0) + 22;
    const x2 = Number(dst.x || 0);
    const y2 = Number(dst.y || 0) + 22;
    const active = edge.active !== false;
    const label = edge.relation || edge.protocol || "flow";
    const dashAttr = active ? "" : 'stroke-dasharray="5 4"';
    return `
          <g class="topology-edge" data-edge-id="${esc(edge.id || `edge-${idx}`)}">
            <line x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}" stroke="${active ? "#38bdf8" : "#64748b"}" stroke-width="1.8" ${dashAttr} opacity="0.82" />
            <text x="${Math.round((x1 + x2) / 2)}" y="${Math.round((y1 + y2) / 2) - 4}" text-anchor="middle" fill="#cbd5e1" font-size="8.5" font-family="JetBrains Mono, monospace">${esc(label.slice(0, 18))}</text>
          </g>`;
  }

  function _renderTopologyNode(node, selectedNodeId) {
    const c = statusColor(node.status);
    const selected = selectedNodeId === node.id;
    const labelText = node.label || node.id;
    const kindText = node.kind || node.status || "";
    return `
          <g class="topology-node cursor-pointer" tabindex="0" role="button" aria-label="${esc(labelText)}" data-node-id="${esc(node.id)}" transform="translate(${Number(node.x || 0)}, ${Number(node.y || 0)})">
            <rect width="146" height="44" rx="7" fill="${c.fill}" stroke="${selected ? "#ffffff" : c.stroke}" stroke-width="${selected ? 2.4 : 1.3}" />
            <circle cx="13" cy="16" r="4" fill="${c.dot}" />
            <text x="23" y="19" fill="#f8fafc" font-size="10" font-weight="700" font-family="Inter, sans-serif">${esc(labelText.slice(0, 21))}</text>
            <text x="11" y="34" fill="#e2e8f0" font-size="8.5" font-family="JetBrains Mono, monospace">${esc(kindText.slice(0, 23))}</text>
          </g>`;
  }

  function renderTopologySvg(graph, selectedNodeId) {
    const g = graph || DEFAULT_GRAPH;
    const rawNodes = Array.isArray(g.nodes) && g.nodes.length ? g.nodes : DEFAULT_GRAPH.nodes;
    const edges = Array.isArray(g.edges) && g.edges.length ? g.edges : DEFAULT_GRAPH.edges;
    const { positioned: nodes, height } = layoutTopologyNodes(rawNodes);
    const nodeById = new Map(nodes.map((n) => [n.id, n]));
    const edgeSvg = edges.map((edge, idx) => _renderTopologyEdge(edge, idx, nodeById)).join("");
    const nodeSvg = nodes.map((node) => _renderTopologyNode(node, selectedNodeId)).join("");
    const selectedNode = nodeById.get(selectedNodeId) || nodes[0];
    return `
      <div class="bg-[#0b1220] border border-slate-700 rounded-lg p-2.5 overflow-x-auto">
        <svg id="cad-topology-svg" viewBox="0 0 720 ${height}" class="w-full h-56 min-w-[540px]" role="img" aria-label="Graf Topologi Sistem Live Commensys">
          ${edgeSvg}
          ${nodeSvg}
        </svg>
        <div class="mt-2 flex flex-wrap items-center justify-between gap-2 text-[11px] font-mono text-slate-300 border-t border-slate-800 pt-2">
          <div><span class="text-sky-300 font-bold">Node Terpilih:</span> <span>${esc(selectedNode?.label || "-")}</span> <span class="text-slate-400">(${esc(selectedNode?.status || "unknown")})</span></div>
          <div class="text-slate-400">${esc(selectedNode?.kind || "")}</div>
        </div>
      </div>`;
  }

  const graphView = { DEFAULT_GRAPH, statusColor, layoutTopologyNodes, renderTopologySvg };
  root.CommensysTopologyParts = { ...(root.CommensysTopologyParts || {}), graphView };
  if (typeof module !== "undefined" && module.exports) module.exports = graphView;
})(typeof globalThis !== "undefined" ? globalThis : window);
