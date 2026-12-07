/** Admin Web CAD real-time WebSocket client with backoff reconnect. */
(function (root) {
  const router = root.CadWsRouter || (typeof require === "function" ? require("./cad_ws_router.js") : null);
  let activeSocket = null;
  let reconnectAttempts = 0;
  let reconnectTimer = null;
  let hydrateTimer = null;

  function scheduleHydrate(hydrateFn) {
    if (typeof hydrateFn === "function" || typeof root.hydrateAuditLogsFromApi === "function") {
      if (hydrateTimer) clearTimeout(hydrateTimer);
      hydrateTimer = setTimeout(() => {
        hydrateTimer = null;
        if (typeof hydrateFn === "function") hydrateFn();
        root.hydrateAuditLogsFromApi?.();
      }, 120);
    }
  }

  function handleWsMessage(payload, opts = {}) {
    return router.routeWsMessage(payload, { ...opts, scheduleHydrate: () => scheduleHydrate(opts.hydrateFn) });
  }

  function safeCloseSocket(socket, reason) {
    try {
      socket.close();
    } catch (err) {
      root.console?.warn?.(`[CadWsClient] ${reason}`, err);
    }
  }

  function connect({
    apiBase,
    bus = root.eventBus,
    mapper = root.CadIncidentMapper,
    hydrateFn = root.hydrateIncidentsFromApi,
    onSos = () => root.playEmergencyAlarm?.() ?? null,
    renderFn = () => root.__commencysRenderAdmin?.(),
    WebSocketImpl = root.WebSocket,
  } = {}) {
    if (typeof WebSocketImpl !== "function") return null;
    if (activeSocket) { safeCloseSocket(activeSocket, "Previous socket close error"); activeSocket = null; }
    if (reconnectTimer) { clearTimeout(reconnectTimer); reconnectTimer = null; }
    try {
      const socket = new WebSocketImpl(router.resolveWsUrl(apiBase));
      activeSocket = socket;
      socket.onopen = () => {
        reconnectAttempts = 0;
        root.CadTelemetryBridge?.fetchTelemetry?.(root.ApiBridge, renderFn);
        root.CadBroadcastMessageBindings?.refreshBroadcastPreview?.(root.ApiBridge);
      };
      socket.onmessage = (event) => {
        try {
          handleWsMessage(JSON.parse(event.data), { bus, mapper, hydrateFn, onSos, renderFn });
        } catch (err) {
          root.console?.warn?.("[CadWsClient] WS frame parse/dispatch error", err);
        }
      };
      socket.onclose = () => {
        if (activeSocket !== socket) return;
        const delayMs = Math.min(15000, 1500 * Math.pow(2, reconnectAttempts));
        reconnectAttempts += 1;
        reconnectTimer = setTimeout(() => connect({ apiBase, bus, mapper, hydrateFn, onSos, renderFn, WebSocketImpl }), delayMs);
      };
      return socket;
    } catch (err) {
      root.console?.warn?.("[CadWsClient] WS connect failed", err);
      return null;
    }
  }

  function disconnect() {
    if (reconnectTimer) { clearTimeout(reconnectTimer); reconnectTimer = null; }
    if (hydrateTimer) { clearTimeout(hydrateTimer); hydrateTimer = null; }
    if (activeSocket) { const s = activeSocket; activeSocket = null; safeCloseSocket(s, "Disconnect close error"); }
  }

  const exportsObj = { resolveWsUrl: router.resolveWsUrl, handleWsMessage, connect, disconnect };
  root.CadWsClient = exportsObj;
  if (typeof module !== "undefined" && module.exports) module.exports = exportsObj;
})(typeof globalThis !== "undefined" ? globalThis : window);
