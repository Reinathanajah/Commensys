/** WebSocket URL resolution and frame dispatch routing for Admin CAD. */
(function (root) {
  const HANDLED_FRAME_TYPES = new Set([
    "incident.sos", "incident.created", "incident.updated", "incident.broadcast",
    "incident.ai_updated", "incident.corrected", "incident.status_adjusted",
    "incident.cancelled", "incident.purged",
    "incident.cluster_updated", "incident.cluster_split",
    "incident.offered", "incident.assignment_accepted", "incident.assignment_rejected",
    "incident.assignment_abandoned", "incident.resolved",
    "incident.contact_unmasked", "call.signal",
    "telemetry.presence_updated", "presence.updated", "presence.offline",
    "reported_account.created", "reported_account.updated", "reported_account.archived",
    "account.deleted",
    "admin.graph_updated", "admin.remote_control", "admin.users_updated", "admin.devices_updated", "audit.updated",
  ]);

  function readAdminJwt() {
    const token = root.sessionStorage?.getItem("commensys_admin_sec_v1");
    if (!token) return "";
    try {
      return JSON.parse(token)?.token || "";
    } catch (err) {
      root.console?.warn?.("[CadWsRouter] Corrupt admin session token", err);
      return "";
    }
  }

  function resolveWsUrl(apiBase) {
    const jwt = readAdminJwt();
    const qs = new URLSearchParams();
    if (jwt) qs.set("token", jwt);
    qs.set("surface", "admin_web");
    const querySuffix = `?${qs.toString()}`;
    if (root.COMMENCYS_WS_BASE) {
      const wsBase = String(root.COMMENCYS_WS_BASE).replace(/\/$/, "");
      return `${wsBase}/ws/alerts${querySuffix}`;
    }
    const baseStr = apiBase || (
      root.location?.port === "1880" || root.location?.port === "8082"
        ? "http://127.0.0.1:8000"
        : root.location?.origin || "http://127.0.0.1:8000"
    );
    const url = new URL(baseStr);
    const proto = url.protocol === "https:" ? "wss:" : "ws:";
    return `${proto}//${url.host}/ws/alerts${querySuffix}`;
  }

  const ADMIN_FRAME_TYPES = new Set([
    "admin.graph_updated", "admin.remote_control", "admin.users_updated",
    "admin.devices_updated", "audit.updated",
  ]);

  function _routePresenceOrAccountFrame(type, payload, { bus, renderFn }) {
    if (type === "telemetry.presence_updated") {
      root.CadTelemetryBridge?.applyTelemetryFrame?.(payload);
      root.CadBroadcastMessageBindings?.refreshBroadcastPreview?.(root.ApiBridge);
      renderFn?.();
      return true;
    }
    if (type === "presence.updated" || type === "presence.offline") {
      root.CadTelemetryBridge?.fetchTelemetry?.(root.ApiBridge, renderFn);
      root.CadFindUserBindings?.fetchAdminUsers?.(root.ApiBridge, renderFn);
      root.CadBroadcastMessageBindings?.refreshBroadcastPreview?.(root.ApiBridge);
      root.CadTicketVolunteersBindings?.refreshExpandedTicketParticipants?.(null, { force: true });
      return true;
    }
    if (type === "reported_account.archived" && payload.report_id) {
      bus?.dismissReportedAccountLocal?.(payload.report_id);
      renderFn?.();
      return true;
    }
    if (type === "reported_account.created" || type === "reported_account.updated") {
      if (payload.report && bus?.upsertReportedAccountFromServer) {
        bus.upsertReportedAccountFromServer(payload.report);
      } else {
        root.CadTelemetryBridge?.fetchReportedAccounts?.(root.ApiBridge, bus, renderFn);
      }
      renderFn?.();
      return true;
    }
    return false;
  }

  function _handleLiveUserDeletion(deletedUid, { bus, renderFn }) {
    const uid = String(deletedUid || "").trim();
    if (!uid) return;
    void root.CadVoiceCall?.endCallsForUser?.(uid);
    if (root.selectedFindUserId === uid) root.selectedFindUserId = null;
    if (Array.isArray(root.findUserDirectory)) {
      root.findUserDirectory = root.findUserDirectory.filter((u) => String(u?.userId || u?.user_id || u?.id || "") !== uid);
    }
    if (root.reporterProfileCache instanceof Map) {
      for (const [tid, entry] of Array.from(root.reporterProfileCache.entries())) {
        if (String(entry?.data?.user_id || "") === uid) {
          root.reporterProfileTicketIds?.delete?.(tid);
          root.reporterProfileDeleteState?.delete?.(tid);
          root.reporterProfileCache.delete(tid);
        }
      }
    }
    root.CadTicketVolunteersBindings?.handleVolunteerLiveRemoval?.(uid);
    root.CadDirectMessageBindings?.clearDirectMessageIfUser?.(uid);
    root.CadTelemetryBridge?.fetchReportedAccounts?.(root.ApiBridge, bus, renderFn);
    root.CadTelemetryBridge?.fetchTelemetry?.(root.ApiBridge, renderFn);
    root.CadBroadcastMessageBindings?.refreshBroadcastPreview?.(root.ApiBridge);
  }

  function _routeAdminOrCallFrame(type, payload, { bus, scheduleHydrate, renderFn }) {
    if (type === "account.deleted") {
      _handleLiveUserDeletion(payload.user_id || payload.target_user_id, { bus, renderFn });
      root.CadFindUserBindings?.fetchAdminUsers?.(root.ApiBridge, renderFn);
      scheduleHydrate?.();
      renderFn?.();
      return true;
    }
    if (ADMIN_FRAME_TYPES.has(type)) {
      root.CommensysTopology?.applyLiveAdminFrame?.(payload);
      if (type === "admin.users_updated") {
        if (payload.action === "user_deleted") {
          _handleLiveUserDeletion(payload.user_id, { bus, renderFn });
        }
        root.CadFindUserBindings?.fetchAdminUsers?.(root.ApiBridge, renderFn);
      }
      scheduleHydrate?.();
      renderFn?.();
      return true;
    }
    if (type === "call.signal" && payload.packet) {
      root.CadVoiceCall?.handleIncomingSignalPacket?.(payload.packet);
      return true;
    }
    if (type === "incident.contact_unmasked") {
      root.showToast?.(`Audit akses kontak dicatat untuk ${payload.incident_id || "insiden"}.`, "info");
      scheduleHydrate?.();
      return true;
    }
    return false;
  }

  function _handlePurgedIncident(type, payload, { bus, scheduleHydrate, renderFn }) {
    const isPurged = type === "incident.purged" || (type === "incident.cancelled" && payload.purged);
    if (!isPurged || !payload.id || !bus?.getIncidents || !bus?.replaceIncidents) return false;
    bus.replaceIncidents(bus.getIncidents().filter((i) => i.id !== payload.id));
    root.expandedTicketIds?.delete?.(payload.id);
    if (root.selectedIncidentId === payload.id) root.selectedIncidentId = null;
    scheduleHydrate?.();
    renderFn?.();
    return true;
  }

  function _applyIncidentObject(payload, { bus, mapper, renderFn }) {
    const incId = payload.incident.id;
    const cur = incId && bus?.getIncident ? bus.getIncident(incId) : null;
    const mapped = cur && mapper.mergeWsFrameIntoIncident
      ? mapper.mergeWsFrameIntoIncident(cur, payload.incident)
      : mapper.normalizeIncidentFromApi?.(payload.incident);
    if (mapped) {
      mapper.upsertMappedIncident(bus, mapped);
      renderFn?.();
    }
  }

  function _applyClusterPatch(payload, { bus, mapper, renderFn }) {
    let patched = false;
    payload.incident_ids.forEach((id) => {
      const cur = bus.getIncident(id);
      if (!cur) return;
      const patch = { cluster_id: payload.cluster_id ?? null, cluster_meta: payload.cluster_meta ?? null };
      const updated = mapper.mergeWsFrameIntoIncident
        ? mapper.mergeWsFrameIntoIncident(cur, patch)
        : { ...cur, clusterId: patch.cluster_id, clusterMeta: patch.cluster_meta };
      mapper.upsertMappedIncident(bus, updated);
      patched = true;
    });
    if (patched) renderFn?.();
  }

  function _applyIncidentPayload(type, payload, ctx) {
    const { bus, mapper, renderFn } = ctx;
    if (payload.incident && mapper?.upsertMappedIncident) {
      _applyIncidentObject(payload, ctx);
      return;
    }
    if (type === "incident.cluster_updated" && Array.isArray(payload.incident_ids) && bus?.getIncident && mapper?.upsertMappedIncident) {
      _applyClusterPatch(payload, ctx);
      return;
    }
    const existing = payload.id && bus?.getIncident ? bus.getIncident(payload.id) : null;
    if (existing && mapper?.mergeWsFrameIntoIncident && mapper?.upsertMappedIncident) {
      mapper.upsertMappedIncident(bus, mapper.mergeWsFrameIntoIncident(existing, payload));
      renderFn?.();
    }
  }

  function routeWsMessage(payload, ctx = {}) {
    if (!payload || typeof payload !== "object") return false;
    const type = payload.type;
    if (type === "new_incident" && payload.incident && ctx.bus?.submitSos) {
      ctx.bus.submitSos(payload.incident);
      return true;
    }
    if (!HANDLED_FRAME_TYPES.has(type)) return false;
    if (_routePresenceOrAccountFrame(type, payload, ctx)) return true;
    if (_routeAdminOrCallFrame(type, payload, ctx)) return true;
    if (_handlePurgedIncident(type, payload, ctx)) return true;
    if (type === "incident.sos" && typeof ctx.onSos === "function") ctx.onSos(payload);
    _applyIncidentPayload(type, payload, ctx);
    const affectedId = payload.id || payload.incident?.id || null;
    root.CadTicketVolunteersBindings?.refreshExpandedTicketParticipants?.(affectedId, { force: true });
    ctx.scheduleHydrate?.();
    return true;
  }

  const exportsObj = { resolveWsUrl, routeWsMessage };
  root.CadWsRouter = exportsObj;
  if (typeof module !== "undefined" && module.exports) module.exports = exportsObj;
})(typeof globalThis !== "undefined" ? globalThis : window);
