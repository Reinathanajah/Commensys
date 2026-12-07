/** CAD Admin HITL API Action Handlers: calls REST API first, never fakes local state on rejection. */
(function (root) {
  function syncReturnedTicket(ticket, bus = root.eventBus, mapper = root.CadIncidentMapper) {
    if (!ticket || !bus || !mapper?.normalizeIncidentFromApi || !mapper?.upsertMappedIncident) return null;
    const mapped = mapper.normalizeIncidentFromApi(ticket);
    mapper.upsertMappedIncident(bus, mapped);
    return mapped;
  }

  function notifyError(err, showToastFn = root.showToast) {
    const detail = err?.detail || err?.message || "Permintaan ditolak backend.";
    if (err?.status === 409) showToastFn?.(`HITL Aktif / Konflik: ${detail}`, "error");
    else if (err?.status === 401 || err?.status === 403) showToastFn?.(`Otorisasi Admin diperlukan: ${detail}`, "error");
    else showToastFn?.(`Gagal menyinkronkan ke server: ${detail}`, "error");
  }

  async function offer(id, volunteerRef, note = "", deps = {}) {
    const api = deps.api || root.ApiBridge, toast = deps.showToast || root.showToast, bus = deps.bus || root.eventBus, mapper = deps.mapper || root.CadIncidentMapper, render = deps.render || root.__commencysRenderAdmin;
    try {
      const updated = await api.offerIncident(id, volunteerRef, note);
      syncReturnedTicket(updated, bus, mapper);
      root.hydrateAuditLogsFromApi?.();
      root.playConfirm?.();
      toast?.(`Penugasan dikirim ke ${volunteerRef || "relawan aktif"}.`, "success");
      render?.();
      return { ok: true, ticket: updated };
    } catch (err) {
      notifyError(err, toast);
      return { ok: false, status: err?.status || 500, detail: err?.detail || err?.message };
    }
  }

  async function correct(id, { urgency, category, aiCategory, reason } = {}, deps = {}) {
    const api = deps.api || root.ApiBridge, toast = deps.showToast || root.showToast, bus = deps.bus || root.eventBus, mapper = deps.mapper || root.CadIncidentMapper, render = deps.render || root.__commencysRenderAdmin;
    try {
      const updated = await api.correctTriage(id, { urgency, category, aiCategory, reason });
      syncReturnedTicket(updated, bus, mapper);
      root.hydrateAuditLogsFromApi?.();
      root.playConfirm?.();
      toast?.(`Koreksi triase ${id} tercatat resmi di server & audit log.`, "success");
      render?.();
      return { ok: true, ticket: updated };
    } catch (err) {
      notifyError(err, toast);
      return { ok: false, status: err?.status || 500, detail: err?.detail || err?.message };
    }
  }

  async function split(id, reason = "", deps = {}) {
    const api = deps.api || root.ApiBridge, toast = deps.showToast || root.showToast, bus = deps.bus || root.eventBus, mapper = deps.mapper || root.CadIncidentMapper, render = deps.render || root.__commencysRenderAdmin;
    const prevClusterId = bus?.getIncident?.(id)?.clusterId || null;
    try {
      const updated = await api.splitCluster(id, reason);
      syncReturnedTicket(updated, bus, mapper);
      if (prevClusterId && bus?.getIncidents && bus?.replaceIncidents) {
        const current = bus.getIncidents();
        const left = current.filter((i) => i.clusterId === prevClusterId);
        if (left.length === 1) bus.replaceIncidents(current.map((i) => (i.id === left[0].id ? { ...i, clusterId: null, clusterMeta: null } : i)));
      }
      root.playConfirm?.();
      toast?.(`Tiket ${id} resmi dipisahkan dari klaster DBSCAN.`, "info");
      render?.();
      return { ok: true, ticket: updated };
    } catch (err) {
      notifyError(err, toast);
      return { ok: false, status: err?.status || 500, detail: err?.detail || err?.message };
    }
  }

  async function resolve(id, note = "", deps = {}) {
    const api = deps.api || root.ApiBridge, toast = deps.showToast || root.showToast, bus = deps.bus || root.eventBus, mapper = deps.mapper || root.CadIncidentMapper, render = deps.render || root.__commencysRenderAdmin;
    try {
      const updated = await api.resolveIncidentApi(id, note);
      syncReturnedTicket(updated, bus, mapper);
      root.hydrateAuditLogsFromApi?.();
      root.playConfirm?.();
      toast?.(`Insiden ${id} diselesaikan resmi di backend.`, "success");
      render?.();
      return { ok: true, ticket: updated };
    } catch (err) {
      notifyError(err, toast);
      return { ok: false, status: err?.status || 500, detail: err?.detail || err?.message };
    }
  }

  async function adjustStatus(id, status, reason = "", deps = {}) {
    const api = deps.api || root.ApiBridge, toast = deps.showToast || root.showToast, bus = deps.bus || root.eventBus, mapper = deps.mapper || root.CadIncidentMapper, render = deps.render || root.__commencysRenderAdmin;
    try {
      const updated = await api.adjustIncidentStatus(id, status, reason);
      syncReturnedTicket(updated, bus, mapper);
      root.hydrateAuditLogsFromApi?.();
      root.playConfirm?.();
      toast?.(`Status ${id} diubah menjadi ${status} dan dicatat ke audit log.`, "success");
      render?.();
      return { ok: true, ticket: updated };
    } catch (err) {
      notifyError(err, toast);
      return { ok: false, status: err?.status || 500, detail: err?.detail || err?.message };
    }
  }

  async function purge(id, reason = "", deps = {}) {
    const api = deps.api || root.ApiBridge, toast = deps.showToast || root.showToast, bus = deps.bus || root.eventBus, render = deps.render || root.__commencysRenderAdmin;
    try {
      const res = await api.purgeIncident(id, reason);
      if (bus?.getIncidents && bus?.replaceIncidents) {
        bus.replaceIncidents(bus.getIncidents().filter((i) => i.id !== id));
      }
      bus?.logAudit?.("OPERATOR", "ADMIN_PURGE", `Event ${id} dipurge permanen${reason ? `: ${reason}` : "."}`, id);
      bus?.emit?.("INCIDENT_PURGED", { id, reason });
      root.hydrateAuditLogsFromApi?.();
      root.playConfirm?.();
      toast?.(`Event ${id} dipurge oleh Admin & notifikasi pembatalan dikirim ke pelapor.`, "success");
      render?.();
      return { ok: true, purged: true, result: res };
    } catch (err) {
      notifyError(err, toast);
      return { ok: false, status: err?.status || 500, detail: err?.detail || err?.message };
    }
  }

  const exportsObj = { offer, correct, split, resolve, adjustStatus, purge };
  root.CadHitlActions = exportsObj;
  if (typeof module !== "undefined" && module.exports) module.exports = exportsObj;
})(typeof globalThis !== "undefined" ? globalThis : window);
