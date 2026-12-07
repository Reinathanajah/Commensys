/* Commensys Admin CAD Command Center · Thin Orchestrator */
const API_BASE_URL =
  window.COMMENCYS_API_BASE ||
  (window.location.port === "1880" || window.location.port === "8082"
    ? "http://127.0.0.1:8000"
    : "");

const iconAvatar = "/assets/Komponen_Avatar_crop.png";
const iconOffline = "/assets/Komponen_Offline_crop.png";
const iconOnline = "/assets/Komponen_Online_crop.png";
const iconTangan = "/assets/Komponen_Tangan_crop.png";
const logoGambar = "/assets/Logo_Gambar_crop.png";
const logoTitle = "/assets/Logo_Title_crop.png";
const L = window.L;

function initAdminView(targetContainer) {
  return window.initAdminWorkspace(targetContainer);
}

function connectSocket() {
  return window.CadWsClient?.connect({ apiBase: API_BASE_URL });
}

async function responderAction(action, incidentId) {
  if (action === "accept" || action === "reject") {
    return window.ApiBridge?.responderDecisionApi(action, incidentId);
  }
  return null;
}

async function resolveIncident(incidentId) {
  return window.CadHitlActions?.resolve(incidentId, "Penyelesaian insiden resmi admin");
}

async function hydrateIncidentsFromApi() {
  try {
    const tickets = await window.ApiBridge?.fetchIncidents(window.CadLocationFilterBindings?.getFetchParams?.());
    if (!Array.isArray(tickets)) return;
    const mapper = window.CadIncidentMapper?.normalizeIncidentFromApi || ((t) => t);
    eventBus.replaceIncidents(tickets.map(mapper).filter(Boolean));
    window.__commencysRenderAdmin?.();
  } catch (err) {
    console.warn("Admin API hydration unavailable:", err?.message || err);
  }
}

async function hydrateAuditLogsFromApi() {
  try {
    const logs = await window.ApiBridge?.fetchAuditLogs?.();
    if (!Array.isArray(logs) || typeof eventBus?.replaceAuditLogs !== "function") return;
    eventBus.replaceAuditLogs(logs);
    window.__commencysRenderAdmin?.();
  } catch (err) {
    console.warn("Admin audit hydration unavailable:", err?.message || err);
  }
}

async function hydrateVolunteersFromApi() {
  try {
    const list = await window.ApiBridge?.fetchVolunteers?.();
    if (!Array.isArray(list)) return;
    window.__cadVolunteers = list.filter((u) => String(u?.role || "").toLowerCase() === "volunteer");
    window.__commencysRenderAdmin?.();
  } catch (err) {
    console.warn("Admin volunteer hydration unavailable:", err?.message || err);
  }
}

async function rehydrateAdminSession() {
  connectSocket();
  await Promise.allSettled([
    hydrateIncidentsFromApi(),
    hydrateAuditLogsFromApi(),
    hydrateVolunteersFromApi(),
    window.CadTelemetryBridge?.fetchTelemetry?.(),
    window.CadTelemetryBridge?.fetchReportedAccounts?.(),
    window.CadFindUserBindings?.fetchAdminUsers?.(),
    window.CadBroadcastMessageBindings?.refreshBroadcastPreview?.(),
  ]);
  if (window.CommensysSecurity?.getToken?.()) {
    window.CadTelemetryBridge?.sendSurfaceHeartbeat?.();
    window.CadTelemetryBridge?.startHeartbeatLoop?.();
  }
}

async function bootstrapAdmin() {
  const preloads = [
    window.CommensysSecurity?.initCsrf?.().catch((err) => {
      console.warn("CSRF init skipped:", err?.message || err);
    }),
    hydrateIncidentsFromApi(),
    hydrateAuditLogsFromApi(),
    hydrateVolunteersFromApi(),
    window.CadTelemetryBridge?.fetchTelemetry?.(),
  ];
  const repReq = window.CadTelemetryBridge?.fetchReportedAccounts?.();
  if (repReq) preloads.push(repReq);
  const usersReq = window.CadFindUserBindings?.fetchAdminUsers?.();
  if (usersReq) preloads.push(usersReq);
  const bcastPrev = window.CadBroadcastMessageBindings?.refreshBroadcastPreview?.();
  if (bcastPrev) preloads.push(bcastPrev);
  await Promise.race([Promise.allSettled(preloads), new Promise((resolve) => setTimeout(resolve, 400))]);
  const target = document.getElementById("view-admin") || document.getElementById("app-root");
  if (target) initAdminView(target);
  connectSocket();
  if (window.CommensysSecurity?.getToken?.()) {
    window.CadTelemetryBridge?.sendSurfaceHeartbeat?.();
    window.CadTelemetryBridge?.startHeartbeatLoop?.();
  }
  window.CommensysTopology?.refreshTopologyAndStatus?.().catch(() => {});
}

if (typeof document !== "undefined") {
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", bootstrapAdmin);
  else bootstrapAdmin();
}

window.initAdminView = initAdminView;
window.bootstrapAdmin = bootstrapAdmin;
window.connectCadSocket = connectSocket;
window.rehydrateAdminSession = rehydrateAdminSession;
window.responderAction = responderAction;
window.resolveIncident = resolveIncident;
window.hydrateIncidentsFromApi = hydrateIncidentsFromApi;
window.hydrateAuditLogsFromApi = hydrateAuditLogsFromApi;
window.hydrateVolunteersFromApi = hydrateVolunteersFromApi;
