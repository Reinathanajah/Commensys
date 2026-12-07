/** Monitor Status Keamanan, Telemetri Rate-Limit/L7, Probe Laya & Remote Control (Bagian 8). */
(function (root) {
  const esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));

  function _sumBlockedTelemetry(telemetry) {
    const keys = ["blocked_payloads", "blocked_l7", "rate_limited", "csrf_rejected"];
    return keys.reduce((total, key) => total + (Number(telemetry[key]) || 0), 0);
  }

  function _renderAuthSection(sec) {
    if (sec.authenticated) {
      const adminName = esc(sec.user?.display_name || sec.user?.id || "Admin");
      const adminId = esc(sec.user?.id || "127.0.0.1 Loopback");
      return `<div class="flex flex-wrap items-center justify-between gap-2 bg-emerald-950/70 border border-emerald-700/60 rounded px-2.5 py-1.5 text-[11px]">
           <div class="flex items-center gap-2"><span class="w-2 h-2 rounded-full bg-emerald-400"></span><span class="font-bold text-emerald-200">Admin Verified: ${adminName}</span><span class="text-emerald-300/80 font-mono">${adminId}</span></div>
           <button id="btn-admin-logout" type="button" class="px-2 py-0.5 rounded bg-slate-800 hover:bg-slate-700 text-slate-200 border border-slate-600 cursor-pointer font-semibold">Keluar Admin</button>
         </div>`;
    }
    return `<form id="admin-security-login-form" class="flex flex-wrap items-center gap-1.5 bg-slate-900 border border-slate-700 rounded px-2.5 py-1.5 text-[11px]">
           <span class="text-amber-300 font-bold mr-1">Remote Control Lock:</span>
           <label for="input-admin-username" class="sr-only">ID atau Display Name Admin</label>
           <input id="input-admin-username" type="text" placeholder="id / display name admin" autocomplete="username" class="bg-slate-950 border border-slate-700 rounded px-2 py-1 text-slate-100 w-36 text-[11px]" />
           <label for="input-admin-password" class="sr-only">Password Admin</label>
           <input id="input-admin-password" type="password" placeholder="password" autocomplete="current-password" class="bg-slate-950 border border-slate-700 rounded px-2 py-1 text-slate-100 w-28 text-[11px]" />
           <button type="submit" class="px-2.5 py-1 rounded bg-sky-600 hover:bg-sky-500 text-white font-bold cursor-pointer">Masuk Admin</button>
         </form>`;
  }

  function _renderSecurityHeader(state, remoteState, chainOk, blockCount, cfgVersion) {
    const chainCls = chainOk ? "bg-emerald-900/60 border-emerald-700 text-emerald-200" : "bg-red-900/60 border-red-700 text-red-200";
    const strictCls = remoteState.strict_admin_auth ? "bg-emerald-700" : "bg-indigo-700";
    return `
        <div class="flex flex-wrap items-center justify-between gap-2">
          <div class="flex items-center gap-2">
            <span class="px-2 py-0.5 rounded bg-sky-900/70 border border-sky-700 text-sky-200 font-mono text-[10px] font-bold uppercase">Loopback Guard · 127.0.0.1</span>
            <span class="px-2 py-0.5 rounded ${chainCls} border font-mono text-[10px] font-bold">Audit Hash-Chain: ${chainOk ? "VALID" : "TAMPERED"}</span>
            <span class="text-[10px] font-mono text-sky-300">Config v${esc(cfgVersion)}</span>
            <span class="text-[10px] font-mono text-slate-300">Blokir L7/Rate: ${esc(blockCount)}</span>
          </div>
          <div class="flex flex-wrap items-center gap-1.5">
            <button id="btn-refresh-topology" type="button" class="px-2.5 py-1 rounded bg-slate-800 hover:bg-slate-700 border border-slate-600 text-slate-100 text-[11px] font-semibold cursor-pointer">Muat Graf Live</button>
            <button id="btn-probe-laya" type="button" class="px-2.5 py-1 rounded bg-amber-700 hover:bg-amber-600 text-white text-[11px] font-semibold cursor-pointer">Uji Laya AI</button>
            <button id="btn-toggle-strict-auth" type="button" class="px-2.5 py-1 rounded ${strictCls} hover:opacity-90 text-white text-[11px] font-semibold cursor-pointer">Strict Auth: ${remoteState.strict_admin_auth ? "ON" : "DEV"}</button>
            <button id="btn-toggle-topology-body" type="button" class="px-2 py-1 rounded bg-slate-800 border border-slate-700 text-slate-200 text-[11px] cursor-pointer">${state.topologyExpanded ? "Tutup Graf" : "Buka Graf"}</button>
          </div>
        </div>`;
  }

  function _renderStatusBanners(state) {
    const errHtml = state.lastError
      ? `<div role="alert" class="bg-red-950/80 border border-red-700 text-red-200 rounded px-2.5 py-1.5 text-[11px]">${esc(state.lastError)}</div>`
      : "";
    const probe = state.layaProbeResult;
    const probeDetail = probe ? (probe.detail || probe.status_code || "ok") : "";
    const probeHtml = probe
      ? `<div class="bg-slate-900 border border-slate-700 rounded px-2.5 py-1.5 text-[11px] font-mono text-slate-200">Laya Probe -> ${esc(probe.url)} · Reachable: <strong>${esc(probe.reachable)}</strong> (${esc(probeDetail)})</div>`
      : "";
    return `${errHtml}${probeHtml}`;
  }

  function renderSecurityAndTopologyPanel(state, graphView) {
    const controlsView = root.CommensysTopologyParts?.controlsView || (typeof require === "function" ? require("./admin_controls_view.js") : null);
    const sec = root.CommensysSecurity?.getSessionState?.() || { authenticated: false, user: null, fingerprint: "web" };
    const graph = state.graph || graphView.DEFAULT_GRAPH;
    const remoteState = graph.flows?.policy || state.securityStatus || {};
    const chainOk = state.auditResult ? state.auditResult.chain_valid !== false : true;
    const blockCount = _sumBlockedTelemetry(state.securityStatus?.telemetry || {});
    const cfgVersion = state.configVersion || state.securityStatus?.version || graph.flows?.version || 1;
    const controlsHtml = sec.authenticated && controlsView ? controlsView.renderRemoteControlsAndRoster(state, remoteState) : "";
    const graphHtml = state.topologyExpanded ? graphView.renderTopologySvg(graph, state.selectedNodeId) : "";

    return `
      <section id="cad-topology-section" aria-label="Topologi Keamanan dan Remote Control" class="border-t border-gray-300 bg-[#0f172a] text-slate-100 p-3 space-y-2.5 text-xs">
        ${_renderSecurityHeader(state, remoteState, chainOk, blockCount, cfgVersion)}
        ${_renderAuthSection(sec)}
        ${controlsHtml}
        ${_renderStatusBanners(state)}
        ${graphHtml}
      </section>`;
  }

  async function refreshTopologyAndStatus(state) {
    const sec = root.CommensysSecurity;
    if (!sec) return;
    state.lastError = "";
    try {
      const [gRes, sRes, aRes] = await Promise.all([
        sec.secureFetch("/api/admin/graph"),
        sec.secureFetch("/api/admin/security/status"),
        sec.secureFetch("/api/admin/admins").catch((err) => { console.warn?.("[RateLimitMonitor] Admins fetch skipped:", err?.message || err); return null; }),
      ]);
      if (gRes.ok) state.graph = await gRes.json();
      if (sRes.ok) state.securityStatus = await sRes.json();
      if (aRes?.ok) {
        const aData = await aRes.json().catch(() => ({}));
        if (Array.isArray(aData.admins)) state.adminRoster = aData.admins;
      }
      state.configVersion = Math.max(state.configVersion || 0, Number(state.graph?.flows?.version || state.securityStatus?.version || 0));
    } catch (err) {
      state.lastError = `Gagal memuat graf topologi: ${err.message}`;
    }
    root.__commencysRenderAdmin?.();
  }

  const monitor = { renderSecurityAndTopologyPanel, refreshTopologyAndStatus };
  root.CommensysTopologyParts = { ...(root.CommensysTopologyParts || {}), monitor };
  if (typeof module !== "undefined" && module.exports) module.exports = monitor;
})(typeof globalThis !== "undefined" ? globalThis : window);
