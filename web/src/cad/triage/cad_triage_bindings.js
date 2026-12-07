/**
 * Binds HITL triage modal, offer dispatch, cluster split, and resolve actions to CadHitlActions.
 */
(function (root) {
  function _bindClick(id, handler) {
    const el = document.getElementById(id);
    if (el && handler) el.onclick = handler;
  }

  function _bindTriageOverrideForm(selected, actions, onCloseModal, render) {
    const triageForm = document.getElementById("triage-override-form");
    if (!triageForm) return;
    triageForm.onsubmit = async (e) => {
      e.preventDefault();
      const urgency = document.getElementById("modal-select-urgency")?.value;
      const category = document.getElementById("modal-select-category")?.value;
      const reason = document.getElementById("modal-input-reason")?.value;
      const result = await actions.correct(selected.id, { urgency, category, reason });
      if (result?.ok) {
        onCloseModal?.();
        render?.();
      }
    };
  }

  async function _runAdminPurge(selected, actions, render) {
    let reason = "Event dibatalkan dan dipurge oleh operator Admin.";
    if (typeof root.prompt === "function") {
      const entered = root.prompt("Alasan Purge / Pembatalan Event:", reason);
      if (entered === null) return;
      reason = entered.trim() || reason;
    }
    await actions.purge(selected.id, reason);
    render?.();
  }

  async function _runRetryLaya(selected, render) {
    try {
      const updated = await root.ApiBridge?.retriageIncident?.(selected.id);
      if (updated && root.CadIncidentMapper?.upsertMappedIncident) {
        root.CadIncidentMapper.upsertMappedIncident(root.eventBus, root.CadIncidentMapper.normalizeIncidentFromApi(updated));
      }
      root.showToast?.("Triase ulang Laya diproses.", "success");
    } catch (err) {
      root.showToast?.(`Triase ulang gagal: ${err?.detail || err?.message || "HTTP error"}`, "error");
    }
    render?.();
  }

  function bindHitlActionButtons(selected, hooks = {}) {
    const actions = root.CadHitlActions;
    const { render, onCloseModal, onOpenModal } = hooks;
    _bindClick("btn-open-triage", onOpenModal);
    _bindClick("btn-cancel-modal", onCloseModal);
    _bindClick("btn-close-modal", onCloseModal);
    if (!selected) return;

    _bindTriageOverrideForm(selected, actions, onCloseModal, render);
    _bindClick("btn-admin-offer", async () => {
      const volunteerRef = document.getElementById("select-offer-volunteer")?.value || "ahmad-relawan";
      await actions.offer(selected.id, volunteerRef, "Penugasan via Admin CAD");
      render?.();
    });
    _bindClick("btn-separate-cluster", async () => {
      await actions.split(selected.id, "Pemisahan manual dispatcher");
      render?.();
    });
    _bindClick("btn-admin-resolve", async () => {
      await actions.resolve(selected.id, "Diselesaikan dari Admin CAD");
      render?.();
    });
    if (actions?.purge) _bindClick("btn-admin-purge", () => _runAdminPurge(selected, actions, render));
    _bindClick("btn-retry-laya", () => _runRetryLaya(selected, render));
  }

  root.CadTriageBindings = { bindHitlActionButtons };
  if (typeof module !== "undefined" && module.exports) {
    module.exports = { bindHitlActionButtons };
  }
})(typeof globalThis !== "undefined" ? globalThis : window);
