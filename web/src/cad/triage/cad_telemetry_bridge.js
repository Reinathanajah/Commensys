/**
 * Real-time Multi-Surface Presence & Moderation API Bridge for Admin Web CAD.
 */
(function (root) {
  const DEFAULT_SURFACES = {
    flutter_app: 0,
    android_widget: 0,
    volunteer_web: 0,
    admin_web: 0,
  };

  let telemetryState = {
    online_total: 0,
    online_reporters: 0,
    online_volunteers: 0,
    online_admins: 0,
    offline_known: 0,
    by_surface: { ...DEFAULT_SURFACES },
    active_sessions: 0,
    session_summaries: [],
    loaded: false,
  };
  let heartbeatTimer = null;

  function getTelemetry() {
    return {
      ...telemetryState,
      by_surface: { ...telemetryState.by_surface },
      session_summaries: [...telemetryState.session_summaries],
    };
  }

  function applyTelemetryFrame(frame) {
    if (!frame || typeof frame !== "object") return getTelemetry();
    telemetryState = {
      online_total: Number(frame.online_total ?? telemetryState.online_total) || 0,
      online_reporters: Number(frame.online_reporters ?? telemetryState.online_reporters) || 0,
      online_volunteers: Number(frame.online_volunteers ?? telemetryState.online_volunteers) || 0,
      online_admins: Number(frame.online_admins ?? telemetryState.online_admins) || 0,
      offline_known: Number(frame.offline_known ?? telemetryState.offline_known) || 0,
      by_surface: { ...DEFAULT_SURFACES, ...(frame.by_surface || telemetryState.by_surface) },
      active_sessions: Number(frame.active_sessions ?? telemetryState.active_sessions) || 0,
      session_summaries: Array.isArray(frame.session_summaries) ? [...frame.session_summaries] : telemetryState.session_summaries,
      loaded: true,
    };
    return getTelemetry();
  }

  async function fetchTelemetry(apiBridge = root.ApiBridge, renderFn = root.__commencysRenderAdmin) {
    if (!apiBridge?.fetchTelemetryPresence) return null;
    try {
      const snap = await apiBridge.fetchTelemetryPresence();
      applyTelemetryFrame(snap);
      renderFn?.();
      return getTelemetry();
    } catch (err) {
      console.warn?.("[CadTelemetry] fetchTelemetry failed", err?.message || err);
      return null;
    }
  }

  async function fetchReportedAccounts(apiBridge = root.ApiBridge, bus = root.eventBus, renderFn = root.__commencysRenderAdmin) {
    if (!apiBridge?.fetchReportedAccounts || !bus?.replaceReportedAccounts) return null;
    try {
      const rows = await apiBridge.fetchReportedAccounts();
      if (Array.isArray(rows)) {
        bus.replaceReportedAccounts(rows);
        renderFn?.();
      }
      return rows;
    } catch (err) {
      if (err?.status === 401 || err?.status === 403) {
        bus.replaceReportedAccounts([]);
        renderFn?.();
      }
      return null;
    }
  }

  async function sendSurfaceHeartbeat(apiBridge = root.ApiBridge) {
    if (!apiBridge?.requestJson || !root.CommensysSecurity?.getToken?.()) return;
    try {
      await apiBridge.requestJson("/api/presence/heartbeat", {
        method: "POST",
        body: JSON.stringify({ client_surface: "admin_web", device_id: "cad-console" }),
      });
    } catch (err) {
      console.debug?.("[CadTelemetry] heartbeat skipped", err?.message || err);
    }
  }

  function stopHeartbeatLoop() {
    if (heartbeatTimer) { clearInterval(heartbeatTimer); heartbeatTimer = null; }
  }

  function startHeartbeatLoop(intervalMs = 30000, apiBridge = root.ApiBridge) {
    stopHeartbeatLoop();
    if (!root.CommensysSecurity?.getToken?.()) return null;
    heartbeatTimer = setInterval(() => { sendSurfaceHeartbeat(apiBridge); }, intervalMs);
    heartbeatTimer?.unref?.();
    return heartbeatTimer;
  }

  const api = {
    getTelemetry,
    applyTelemetryFrame,
    fetchTelemetry,
    fetchReportedAccounts,
    sendSurfaceHeartbeat,
    startHeartbeatLoop,
    stopHeartbeatLoop,
  };
  root.CadTelemetryBridge = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);
