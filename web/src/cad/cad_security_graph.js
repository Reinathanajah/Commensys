/** Commensys CAD Security Status, Remote Control, SVG Topology Graph & Audit Explorer Facade. */
(function (root) {
  const parts = root.CommensysTopologyParts || {};
  const graphView = parts.graphView || (typeof require === "function" ? require("./security/security_graph_view.js") : null);
  const monitor = parts.monitor || (typeof require === "function" ? require("./security/rate_limit_monitor.js") : null);
  const auditView = parts.auditView || (typeof require === "function" ? require("./security/audit_explorer_view.js") : null);
  const secEvents = parts.securityEvents || (typeof require === "function" ? require("./security/security_events.js") : null);

  if (!graphView || !monitor || !auditView) {
    throw new Error("CommensysTopology submodules must be loaded before cad_security_graph.js.");
  }

  const state = {
    graph: null,
    securityStatus: null,
    auditResult: null,
    layaProbeResult: null,
    configVersion: 0,
    adminRoster: [],
    selectedNodeId: "api_ingress",
    auditFilters: { q: "", actor: "ALL", source: "all", limit: 200, year: "", month: "", day: "" },
    busy: false,
    lastError: "",
    topologyExpanded: true,
  };

  function _applyFlowsPolicy(payload, incomingVersion) {
    if (!payload.flows || typeof payload.flows !== "object") return;
    state.graph = { ...(state.graph || graphView.DEFAULT_GRAPH), flows: payload.flows };
    if (!payload.flows.policy) return;
    state.securityStatus = {
      ...(state.securityStatus || {}),
      ...payload.flows.policy,
      version: incomingVersion || state.configVersion || 1,
      updated_by: payload.updated_by ?? payload.flows.updated_by ?? null,
    };
  }

  function _applyGraphUpdateFrame(payload) {
    const incomingVersion = Number(payload.version ?? payload.flows?.version ?? 0);
    if (incomingVersion && state.configVersion && incomingVersion < state.configVersion) return false;
    if (incomingVersion) state.configVersion = incomingVersion;
    _applyFlowsPolicy(payload, incomingVersion);
    if (payload.laya) state.layaProbeResult = payload.laya;
    if (root.CommensysSecurity?.authenticated && !payload.flows) monitor.refreshTopologyAndStatus(state);
    return true;
  }

  function applyLiveAdminFrame(payload) {
    if (!payload || typeof payload !== "object") return false;
    if (payload.type === "admin.users_updated") {
      if (Array.isArray(payload.admins)) state.adminRoster = payload.admins;
      if (root.CommensysSecurity?.authenticated) monitor.refreshTopologyAndStatus(state);
      return true;
    }
    if (payload.type === "admin.graph_updated" || payload.type === "admin.remote_control") {
      return _applyGraphUpdateFrame(payload);
    }
    return false;
  }

  const bindSecurityAndTopologyEvents = () => secEvents?.bindSecurityEvents?.(state, monitor, auditView);

  const graphApi = {
    state,
    DEFAULT_GRAPH: graphView.DEFAULT_GRAPH,
    renderTopologySvg: (graph) => graphView.renderTopologySvg(graph, state.selectedNodeId),
    renderSecurityAndTopologyPanel: () => monitor.renderSecurityAndTopologyPanel(state, graphView),
    renderAuditDateSelects: () => auditView.renderAuditDateSelects(state),
    renderAuditExplorerControls: () => auditView.renderAuditExplorerControls(state),
    filterLocalAuditLogs: (logs) => auditView.filterLocalAuditLogs(state, logs),
    buildAuditExportFilename: (format) => auditView.buildAuditExportFilename(state, format),
    refreshTopologyAndStatus: () => monitor.refreshTopologyAndStatus(state),
    applyLiveAdminFrame,
    queryAuditFromBackend: () => auditView.queryAuditFromBackend(state),
    exportAudit: (format) => auditView.exportAudit(state, format),
    bindSecurityAndTopologyEvents,
  };

  root.CommensysTopology = graphApi;
  root.renderSecurityAndTopologyPanel = graphApi.renderSecurityAndTopologyPanel;
  root.renderAuditDateSelects = graphApi.renderAuditDateSelects;
  root.renderAuditExplorerControls = graphApi.renderAuditExplorerControls;
  root.bindSecurityAndTopologyEvents = bindSecurityAndTopologyEvents;
  if (typeof module !== "undefined" && module.exports) module.exports = graphApi;
})(typeof globalThis !== "undefined" ? globalThis : window);
