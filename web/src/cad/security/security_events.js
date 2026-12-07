/** Admin Security Login, Topology Controls & Audit Explorer Event Bindings. */
(function (root) {
  const _byId = (id) => document.getElementById(id);

  function _bindAdminAuthEvents(state, monitor) {
    const loginForm = _byId("admin-security-login-form");
    if (loginForm) {
      loginForm.onsubmit = async (e) => {
        e.preventDefault();
        const u = _byId("input-admin-username")?.value?.trim() || "";
        const p = _byId("input-admin-password")?.value || "";
        state.lastError = "";
        try {
          await root.CommensysSecurity.adminLogin(u, p);
          root.showToast?.(`Admin '${u}' terverifikasi.`, "success");
          await monitor.refreshTopologyAndStatus(state);
          await root.rehydrateAdminSession?.();
        } catch (err) {
          state.lastError = err.message;
          root.__commencysRenderAdmin?.();
        }
      };
    }
    const logoutBtn = _byId("btn-admin-logout");
    if (logoutBtn) {
      logoutBtn.onclick = () => {
        root.CadTelemetryBridge?.stopHeartbeatLoop?.();
        root.CommensysSecurity.adminLogout();
        root.showToast?.("Sesi admin ditutup.", "info");
        root.__commencysRenderAdmin?.();
      };
    }
  }

  async function _probeLayaAction(state) {
    state.lastError = "";
    try {
      const res = await root.CommensysSecurity.secureFetch("/api/admin/laya/probe", { method: "POST", body: JSON.stringify({}) });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(data.detail || `HTTP ${res.status}`);
      state.layaProbeResult = data;
    } catch (err) {
      state.lastError = err.message;
    }
    root.__commencysRenderAdmin?.();
  }

  async function _toggleStrictAuthAction(state, monitor) {
    state.lastError = "";
    try {
      const sec = root.CommensysSecurity;
      const current = Boolean(state.graph?.flows?.policy?.strict_admin_auth ?? state.securityStatus?.strict_admin_auth);
      const jit = await sec.issueJitToken();
      const res = await sec.secureFetch("/api/admin/remote/control", {
        method: "POST",
        headers: { "X-JIT-Token": jit },
        body: JSON.stringify({ command: current ? "disable_strict_admin" : "enable_strict_admin" }),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(data.detail || `HTTP ${res.status}`);
      root.showToast?.("Remote control diperbarui.", "success");
      await monitor.refreshTopologyAndStatus(state);
    } catch (err) {
      state.lastError = err.message;
      root.__commencysRenderAdmin?.();
    }
  }

  function _bindTopologyActionEvents(state, monitor) {
    const refreshBtn = _byId("btn-refresh-topology");
    if (refreshBtn) refreshBtn.onclick = () => monitor.refreshTopologyAndStatus(state);
    const toggleBodyBtn = _byId("btn-toggle-topology-body");
    if (toggleBodyBtn) toggleBodyBtn.onclick = () => { state.topologyExpanded = !state.topologyExpanded; root.__commencysRenderAdmin?.(); };
    const probeBtn = _byId("btn-probe-laya");
    if (probeBtn) probeBtn.onclick = () => _probeLayaAction(state);
    const strictBtn = _byId("btn-toggle-strict-auth");
    if (strictBtn) strictBtn.onclick = () => _toggleStrictAuthAction(state, monitor);
    for (const el of document.querySelectorAll(".topology-node")) {
      const selectNode = () => {
        const id = el.getAttribute("data-node-id");
        if (id) { state.selectedNodeId = id; root.__commencysRenderAdmin?.(); }
      };
      el.onclick = selectNode;
      el.onkeydown = (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); selectNode(); } };
    }
  }

  async function _syncAuditDateFilter(state, auditView, patch) {
    await root.CadMotion?.collapseSelector?.("#cad-audit-acc");
    Object.assign(state.auditFilters, patch);
    auditView.normalizeAuditDateFilters?.(state);
    root.CadMotion?.markOpen?.("audit");
    if (state.auditFilters.year && root.CommensysSecurity?.getToken?.()) await auditView.queryAuditFromBackend(state);
    else { state.auditResult = null; root.__commencysRenderAdmin?.(); }
  }

  function _bindAuditFilterEvents(state, auditView) {
    const searchEl = _byId("input-audit-search");
    if (searchEl) {
      searchEl.oninput = (e) => {
        state.auditFilters.q = e.target.value;
        if (!state.auditFilters.q.trim()) state.auditResult = null;
        root.__commencysRenderAdmin?.();
      };
      searchEl.onkeydown = (e) => { if (e.key === "Enter") { e.preventDefault(); auditView.queryAuditFromBackend(state); } };
    }
    const setFilterOnChange = (id, key) => {
      const el = _byId(id);
      if (el) el.onchange = (e) => { state.auditFilters[key] = e.target.value; root.__commencysRenderAdmin?.(); };
    };
    setFilterOnChange("select-audit-actor", "actor");
    setFilterOnChange("select-audit-source", "source");
    const bindDate = (id, fn) => { const el = _byId(id); if (el) el.onchange = (e) => _syncAuditDateFilter(state, auditView, fn(e.target.value)); };
    bindDate("select-audit-year", (v) => ({ year: v, month: "", day: "" }));
    bindDate("select-audit-month", (v) => ({ month: v, day: "" }));
    bindDate("select-audit-day", (v) => ({ day: v }));
    const queryBtn = _byId("btn-audit-query");
    if (queryBtn) queryBtn.onclick = () => auditView.queryAuditFromBackend(state);
    const csvBtn = _byId("btn-audit-export-csv");
    if (csvBtn) csvBtn.onclick = () => auditView.exportAudit(state, "csv");
    const jsonBtn = _byId("btn-audit-export-json");
    if (jsonBtn) jsonBtn.onclick = () => auditView.exportAudit(state, "json");
  }

  function bindSecurityEvents(state, monitor, auditView) {
    if (typeof document === "undefined") return;
    _bindAdminAuthEvents(state, monitor);
    _bindTopologyActionEvents(state, monitor);
    _bindAuditFilterEvents(state, auditView);
    const controlsView = root.CommensysTopologyParts?.controlsView || (typeof require === "function" ? require("./admin_controls_view.js") : null);
    controlsView?.bindRemoteControlsAndRoster?.(state, monitor);
  }

  root.CommensysTopologyParts = root.CommensysTopologyParts || {};
  root.CommensysTopologyParts.securityEvents = { bindSecurityEvents };
  if (typeof module !== "undefined" && module.exports) module.exports = { bindSecurityEvents };
})(typeof globalThis !== "undefined" ? globalThis : window);
