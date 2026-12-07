/** CAD Blur-Confirm & Graceful Fadeout Slide-Left Permanent Account Deletion Helper. */
(function (root) {
  function patchReporterPane(id, bindActionsFn, focusSel = null) {
    const pane = root.document?.querySelector?.(`.cad-reporter-pane[data-ticket-id="${id}"]`);
    const inc = typeof eventBus !== "undefined" ? eventBus.getIncident?.(id) : null;
    if (!pane || !inc || typeof root.renderReporterProfilePane !== "function") return;
    const entry = typeof reporterProfileCache !== "undefined" ? reporterProfileCache.get(id) : null;
    const delState = typeof reporterProfileDeleteState !== "undefined" ? reporterProfileDeleteState.get(id) : null;
    pane.innerHTML = root.renderReporterProfilePane(inc, entry, delState);
    bindActionsFn(pane);
    if (focusSel) pane.querySelector?.(focusSel)?.focus?.({ preventScroll: true });
  }

  async function fadeOutAndRemoveTickets(ids) {
    const cards = ids.map((tid) => root.document?.querySelector?.(`.ticket-card[data-id="${tid}"]`)).filter(Boolean);
    if (cards.length > 0) {
      const waits = [];
      for (const card of cards) {
        card.classList?.add?.("cad-ticket-fade-slide-left");
        for (const anim of (typeof card.getAnimations === "function" ? card.getAnimations() : [])) waits.push(anim.finished);
      }
      if (waits.length > 0) await Promise.race([Promise.allSettled(waits), new Promise((r) => setTimeout(r, 320))]);
    }
    if (root.eventBus?.getIncidents && root.eventBus?.replaceIncidents) {
      const idSet = new Set(ids);
      root.eventBus.replaceIncidents(root.eventBus.getIncidents().filter((i) => !idSet.has(i.id)));
    }
  }

  async function executeReporterAccountDelete(id, userId, bindActionsFn, slideMap) {
    if (typeof reporterProfileDeleteState !== "undefined") reporterProfileDeleteState.set(id, "deleting");
    patchReporterPane(id, bindActionsFn);
    try {
      const res = await root.ApiBridge?.deleteUser?.(userId, true);
      await root.CadVoiceCall?.endCallsForUser?.(userId);
      root.CadDirectMessageBindings?.clearDirectMessageIfUser?.(userId);
      const localMatches = (root.eventBus?.getIncidents?.() || []).filter((i) => (i.reporterRef || i.reporter_ref) === userId).map((i) => i.id);
      const purgeIds = Array.from(new Set([...(Array.isArray(res?.purged_incident_ids) ? res.purged_incident_ids : []), ...localMatches]));
      for (const pid of purgeIds) {
        reporterProfileTicketIds?.delete?.(pid);
        reporterProfileDeleteState?.delete?.(pid);
        reporterProfileCache?.delete?.(pid);
        expandedTicketIds?.delete?.(pid);
        if (typeof selectedIncidentId !== "undefined" && selectedIncidentId === pid) selectedIncidentId = null;
      }
      if (typeof reporterProfileCache !== "undefined") {
        for (const [k, v] of reporterProfileCache.entries()) if (v?.data?.user_id === userId) reporterProfileCache.delete(k);
      }
      slideMap?.delete?.(id);
      await fadeOutAndRemoveTickets(purgeIds);
      root.eventBus?.logAudit?.("OPERATOR", "ADMIN_DELETE_USER", `Admin menghapus akun ${userId} dan ${purgeIds.length} event terkait.`);
      root.showToast?.("Akun pengguna dan seluruh event terkait dihapus permanen.", "success");
      await Promise.allSettled([
        root.hydrateIncidentsFromApi?.(),
        root.hydrateAuditLogsFromApi?.(),
        root.CadTelemetryBridge?.fetchTelemetry?.(),
        root.CadTelemetryBridge?.fetchReportedAccounts?.(),
        root.CadFindUserBindings?.fetchAdminUsers?.(),
      ]);
      (typeof render === "function" ? render : root.__commencysRenderAdmin)?.();
    } catch (err) {
      if (typeof reporterProfileDeleteState !== "undefined") reporterProfileDeleteState.delete(id);
      patchReporterPane(id, bindActionsFn, ".btn-profile-delete-user");
      root.showToast?.(`Gagal menghapus akun: ${err?.detail || err?.message || "HTTP error"}`, "error");
    }
  }

  root.CadReporterDeleteAction = { patchReporterPane, fadeOutAndRemoveTickets, executeReporterAccountDelete };
  if (typeof module !== "undefined" && module.exports) module.exports = root.CadReporterDeleteAction;
})(typeof globalThis !== "undefined" ? globalThis : window);
