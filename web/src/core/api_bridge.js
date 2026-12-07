/** Commensys Admin Web CAD REST API Bridge. */
(function (root) {
  const mappers = root.ApiBridgeMappers || (typeof require === "function" ? require("./bridge/payload_mappers.js") : null);
  const { ApiHttpError, toBackendCategory, toBackendUrgency } = mappers;

  async function requestJson(route, options = {}) {
    const fetcher = root.CommensysSecurity?.secureFetch;
    let response;
    if (typeof fetcher === "function") {
      response = await fetcher(route, options);
    } else {
      const base = (root.API_BASE_URL || root.COMMENCYS_API_BASE || root.location?.origin || "http://127.0.0.1:8000").replace(/\/$/, "");
      const headers = { Accept: "application/json", ...(options.headers || {}) };
      if (options.body && !headers["Content-Type"]) headers["Content-Type"] = "application/json";
      response = await fetch(`${base}${route}`, { ...options, headers });
    }
    const payload = await response.json().catch(() => ({}));
    if (!response.ok) {
      const detail = typeof payload?.detail === "string"
        ? payload.detail
        : JSON.stringify(payload?.detail || `API error (${response.status})`);
      throw new ApiHttpError(response.status, detail);
    }
    return payload;
  }

  const postJson = (route, bodyObj) =>
    requestJson(route, { method: "POST", body: JSON.stringify(bodyObj) });

  const apiBridge = {
    ApiHttpError,
    toBackendCategory,
    toBackendUrgency,
    requestJson,
    fetchIncidents: (params = {}) => {
      const qs = new URLSearchParams();
      if (params && typeof params === "object") {
        for (const k of ["center_lat", "center_lng", "radius_m", "admin_level", "region_name", "region_code"]) {
          if (params[k] !== undefined && params[k] !== null && String(params[k]).trim() !== "") qs.set(k, String(params[k]));
        }
      }
      const suffix = qs.toString();
      return requestJson(`/api/incidents${suffix ? `?${suffix}` : ""}`, { headers: { Accept: "application/json" } });
    },
    fetchWilayahProvinces: () => requestJson("/api/geo/wilayah/provinces"),
    fetchWilayahRegencies: (provId = "") => requestJson(provId ? `/api/geo/wilayah/regencies/${encodeURIComponent(provId)}` : "/api/geo/wilayah/regencies"),
    fetchWilayahDistricts: (regId) => requestJson(`/api/geo/wilayah/districts/${encodeURIComponent(regId)}`),
    fetchWilayahVillages: (distId) => requestJson(`/api/geo/wilayah/villages/${encodeURIComponent(distId)}`),
    resolveWilayahScope: (params = {}) => {
      const qs = new URLSearchParams();
      for (const [k, v] of Object.entries(params || {})) {
        if (v !== undefined && v !== null && String(v).trim() !== "") qs.set(k, String(v));
      }
      return requestJson(`/api/geo/wilayah/resolve?${qs.toString()}`);
    },
    autoLocateDevice: (body = {}) => postJson("/api/geo/auto-locate", body),
    reverseGeocode: (lat, lng) => requestJson(`/api/geo/reverse?lat=${encodeURIComponent(lat)}&lng=${encodeURIComponent(lng)}`),
    fetchReviewQueue: () => requestJson("/api/review-queue", { headers: { Accept: "application/json" } }),
    fetchAuditLogs: async (incidentId) => {
      const isAuth = Boolean(root.CommensysSecurity?.getSessionState?.()?.authenticated);
      if (isAuth && !incidentId) {
        try {
          const data = await requestJson("/api/audit/query?limit=50", { headers: { Accept: "application/json" } });
          if (Array.isArray(data?.items)) return data.items;
        } catch (err) {
          // Fall back to public incident audit endpoint if /api/audit/query rejects
          console.warn?.("[ApiBridge] /api/audit/query fallback:", err?.message || err);
        }
      }
      return requestJson(`/api/audit${incidentId ? `?incident_id=${encodeURIComponent(incidentId)}` : ""}`, {
        headers: { Accept: "application/json" },
      });
    },
    offerIncident: (id, volunteerRef, note = "") => {
      const refs = Array.isArray(volunteerRef) ? volunteerRef.filter(Boolean).map(String) : [];
      const firstRef = refs.length ? refs[0] : (volunteerRef ? String(volunteerRef) : "");
      return postJson(`/api/incidents/${encodeURIComponent(id)}/offer`, {
        ...(firstRef ? { volunteer_ref: firstRef } : {}),
        ...(refs.length ? { volunteer_refs: refs } : {}),
        ...(note ? { note: String(note) } : {}),
      });
    },
    retriageIncident: (id) => postJson(`/api/incidents/${encodeURIComponent(id)}/triage/retry`, {}),
    fetchVolunteers: () => requestJson("/api/directory/community", { headers: { Accept: "application/json" } }),
    correctTriage: (id, { urgency, category, aiCategory, reason } = {}) =>
      postJson(`/api/incidents/${encodeURIComponent(id)}/correct`, {
        ...(aiCategory || category ? { ai_category: toBackendCategory(aiCategory || category) } : {}),
        ...(urgency ? { urgency: toBackendUrgency(urgency) } : {}),
        ...(reason ? { reason: String(reason) } : {}),
      }),
    splitCluster: (id, reason = "") => postJson(`/api/incidents/${encodeURIComponent(id)}/split`, reason ? { reason } : {}),
    recomputeClusters: (cfg = {}) => postJson("/api/clusters/recompute", cfg),
    deduplicateCluster: (id, duplicateIds = []) =>
      postJson(`/api/incidents/${encodeURIComponent(id)}/deduplicate`, { duplicate_ids: duplicateIds }),
    unmaskContact: (id, opts) => requestJson(`/api/incidents/${encodeURIComponent(id)}/contact-access`, opts && opts.intent ? { method: "POST", body: JSON.stringify({ intent: opts.intent }) } : { method: "POST" }),
    fetchReporterProfile: (id) => requestJson(`/api/incidents/${encodeURIComponent(id)}/reporter-profile?surface=admin_web`),
    fetchIncidentParticipants: (id) => requestJson(`/api/incidents/${encodeURIComponent(id)}/participants?surface=admin_web`),
    fetchCallIceConfig: () => requestJson("/api/calls/ice-config?surface=admin_web"),
    sendCallSignal: (eventId, targetUserId, body) => postJson(`/api/incidents/${encodeURIComponent(eventId)}/calls/${encodeURIComponent(targetUserId)}/signal?surface=admin_web`, body),
    pollCallSignals: (afterMs = 0) => requestJson(`/api/calls/signals?surface=admin_web&after_ms=${Number(afterMs) || 0}`),
    clearCallSignals: (callId = "") => requestJson(`/api/calls/signals?surface=admin_web${callId ? `&call_id=${encodeURIComponent(callId)}` : ""}`, { method: "DELETE" }),
    mergeCallSessions: (body = {}) => postJson("/api/calls/sessions/merge?surface=admin_web", body),
    splitCallSession: (body = {}) => postJson("/api/calls/sessions/split?surface=admin_web", body),
    updateCallSessionMedia: (sessionId, mediaType) =>
      requestJson(`/api/calls/sessions/${encodeURIComponent(sessionId)}/media?surface=admin_web`, {
        method: "PATCH",
        body: JSON.stringify({ mediaType }),
      }),
    fetchCallSessions: (status = "") =>
      requestJson(`/api/calls/sessions?surface=admin_web${status ? `&status=${encodeURIComponent(status)}` : ""}`),
    mintLiveKitToken: (sessionId, roomName = "") =>
      postJson("/api/calls/livekit/token?surface=admin_web", { sessionId, ...(roomName ? { roomName } : {}) }),
    deleteUser: (userId, force = false) =>
      requestJson(`/api/users/${encodeURIComponent(userId)}${force ? "?force=true" : ""}`, { method: "DELETE" }),
    fetchTelemetryPresence: () => requestJson("/api/telemetry/presence"),
    fetchResponderLocation: (id) => requestJson(`/api/incidents/${encodeURIComponent(id)}/responder-location`),
    fetchRoutes: (oLat, oLng, dLat, dLng, profile = "driving") => {
      const qs = new URLSearchParams({
        from_lat: String(oLat),
        from_lng: String(oLng),
        to_lat: String(dLat),
        to_lng: String(dLng),
        profile: String(profile || "driving"),
        alternatives: "true",
      });
      return requestJson(`/api/routes?${qs.toString()}`);
    },
    fetchReportedAccounts: () => requestJson("/api/reported-accounts"),
    fetchAdminUsers: (query = "") => {
      const q = String(query || "").trim();
      return requestJson(`/api/admin/users${q ? `?q=${encodeURIComponent(q)}` : ""}`, { headers: { Accept: "application/json" } });
    },
    previewAdminBroadcast: (body = {}) => postJson("/api/admin/broadcast-messages/preview", body),
    sendAdminBroadcastMessage: (body = {}) => postJson("/api/admin/broadcast-messages", body),
    sendAdminDirectMessage: (body = {}) => postJson("/api/admin/direct-messages", body),
    updateReportedAccount: (id, body = {}) =>
      requestJson(`/api/reported-accounts/${encodeURIComponent(id)}`, { method: "PATCH", body: JSON.stringify(body) }),
    hideReportedAccount: (id) =>
      requestJson(`/api/reported-accounts/${encodeURIComponent(id)}/hide`, { method: "POST" }),
    resolveIncidentApi: (id, note = "") => postJson(`/api/incidents/${encodeURIComponent(id)}/resolve`, note ? { note } : {}),
    adjustIncidentStatus: (id, status, reason = "") =>
      postJson(`/api/incidents/${encodeURIComponent(id)}/status`, {
        status: mappers.toBackendStatus ? mappers.toBackendStatus(status) : String(status || "broadcast"),
        ...(reason ? { reason: String(reason) } : {}),
      }),
    purgeIncident: (id, reason = "") =>
      postJson(`/api/incidents/${encodeURIComponent(id)}/purge`, reason ? { reason: String(reason) } : {}),
    responderDecisionApi: (action, id, body = {}) => postJson(`/api/incidents/${encodeURIComponent(id)}/${action}`, body),
  };

  root.ApiBridge = apiBridge;
  if (typeof module !== "undefined" && module.exports) module.exports = apiBridge;
})(typeof globalThis !== "undefined" ? globalThis : window);
