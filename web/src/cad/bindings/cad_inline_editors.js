/** CAD Inline Level, Status, Purge Event & DBSCAN Cluster Bindings. */
(function (root) {
  function _bindToggleSet(selector, idSet, kind = "") {
    for (const btn of document.querySelectorAll(selector)) {
      btn.onclick = async (e) => {
        e.stopPropagation();
        const id = btn.getAttribute("data-id");
        if (!id || !idSet) return;
        const key = kind ? `inline:${kind}:${id}` : "";
        if (idSet.has(id)) {
          if (key) await root.CadMotion?.collapseSelector?.(`[data-acc-key="${key}"]`);
          idSet.delete(id);
        } else {
          if (key) root.CadMotion?.markOpen?.(key);
          idSet.add(id);
        }
        render();
      };
    }
  }

  function _bindCancelSet(selector, idSet, kind = "") {
    for (const btn of document.querySelectorAll(selector)) {
      btn.onclick = async (e) => {
        e.stopPropagation();
        const id = btn.getAttribute("data-id");
        if (!id || !idSet) return;
        if (kind) await root.CadMotion?.collapseSelector?.(`[data-acc-key="inline:${kind}:${id}"]`);
        idSet.delete(id);
        render();
      };
    }
  }

  function bindInlineLevelEvents() {
    _bindToggleSet(".btn-toggle-edit-level", editingLevelTicketIds, "level");
    _bindCancelSet(".btn-cancel-edit-level", editingLevelTicketIds, "level");
    for (const form of document.querySelectorAll(".form-save-level")) {
      form.onsubmit = async (e) => {
        e.preventDefault(); e.stopPropagation();
        const id = form.getAttribute("data-id");
        if (!id || !eventBus.getIncident(id)) return;
        const newLevel = form.querySelector(".input-new-level")?.value || "Urgent";
        const reason = form.querySelector(".input-level-reason")?.value || "";
        const res = await root.CadHitlActions?.correct?.(id, { urgency: newLevel, reason });
        if (res?.ok) { editingLevelTicketIds.delete(id); render(); }
      };
    }
  }

  function bindInlineStatusEvents() {
    _bindToggleSet(".btn-toggle-edit-status", editingStatusTicketIds, "status");
    _bindCancelSet(".btn-cancel-edit-status", editingStatusTicketIds, "status");
    for (const form of document.querySelectorAll(".form-save-status")) {
      form.onsubmit = async (e) => {
        e.preventDefault(); e.stopPropagation();
        const id = form.getAttribute("data-id");
        if (!id || !eventBus.getIncident(id)) return;
        const label = form.querySelector(".input-new-status")?.value || "Broadcasting";
        const reason = form.querySelector(".input-status-reason")?.value || "";
        const nextCode = mapStatusLabelToCode(label);
        const fn = root.CadHitlActions?.adjustStatus;
        const res = fn ? await fn(id, nextCode, reason) : null;
        if (res?.ok) {
          editingStatusTicketIds.delete(id);
          render();
          root.CadTicketVolunteersBindings?.refreshTicketParticipants?.(id, { force: true });
        }
      };
    }
    bindInlinePurgeEvents();
  }

  function bindInlinePurgeEvents(opts = {}) {
    const renderFn = opts?.render || (typeof render === "function" ? render : root.__commencysRenderAdmin);
    for (const btn of document.querySelectorAll(".btn-toggle-purge-event")) {
      btn.onclick = async (e) => {
        e.preventDefault(); e.stopPropagation();
        const id = btn.getAttribute("data-id");
        if (!id || btn.disabled) return;
        btn.disabled = true;
        try {
          const res = await root.CadHitlActions?.purge?.(id, "");
          if (res?.ok) {
            if (typeof editingPurgeTicketIds !== "undefined") editingPurgeTicketIds?.delete?.(id);
            if (typeof expandedTicketIds !== "undefined") expandedTicketIds?.delete?.(id);
            if (typeof selectedIncidentId !== "undefined" && selectedIncidentId === id) selectedIncidentId = null;
            renderFn?.();
          }
        } finally {
          btn.disabled = false;
        }
      };
    }
  }

  function bindInlineDbscanEvents() {
    _bindToggleSet(".btn-toggle-edit-dbscan", editingDbscanTicketIds, "dbscan");
    _bindCancelSet(".btn-cancel-edit-dbscan", editingDbscanTicketIds, "dbscan");
    for (const btn of document.querySelectorAll(".btn-deduplicate-dbscan")) {
      btn.onclick = async (e) => {
        e.stopPropagation();
        const id = btn.getAttribute("data-id");
        if (!id) return;
        try {
          const res = await root.ApiBridge?.deduplicateCluster?.(id);
          const keptId = res?.primary_incident_id || id;
          root.playConfirm?.();
          root.showToast?.(keptId !== id ? `Klaster dideduplikasi ke tiket terawal ${formatTicketId(keptId)}.` : `Tiket ${formatTicketId(id)} berhasil dideduplikasi.`, "success");
          editingDbscanTicketIds.delete(id);
          if (keptId && typeof selectedIncidentId !== "undefined") selectedIncidentId = keptId;
          await root.hydrateIncidentsFromApi?.();
        } catch (err) {
          root.showToast?.(`Gagal deduplikasi: ${err?.detail || err?.message || "HTTP error"}`, "error");
        }
        render();
      };
    }
    for (const btn of document.querySelectorAll(".btn-submit-edit-dbscan")) {
      btn.onclick = async (e) => {
        e.stopPropagation();
        const id = btn.getAttribute("data-id");
        if (!id) return;
        let reason = "Pemisahan manual dispatcher";
        if (typeof root.prompt === "function") {
          const entered = root.prompt("Alasan pemisahan tiket dari klaster DBSCAN:", reason);
          if (entered === null) return;
          reason = entered.trim() || reason;
        }
        const res = await root.CadHitlActions?.split?.(id, reason);
        if (res?.ok) { editingDbscanTicketIds.delete(id); render(); }
      };
    }
  }

  root.bindInlineLevelEvents = bindInlineLevelEvents;
  root.bindInlineStatusEvents = bindInlineStatusEvents;
  root.bindInlinePurgeEvents = bindInlinePurgeEvents;
  root.bindInlineDbscanEvents = bindInlineDbscanEvents;
})(typeof globalThis !== "undefined" ? globalThis : window);
