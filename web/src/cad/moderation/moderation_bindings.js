/** Reported Account UI Bindings: CardBox Slide-Right Archive, Recipient Circles Gate, Party Call & Blur Delete. */
(function (root) {
  const _recMap = () => (root.__cadModRecipientState = root.__cadModRecipientState || new Map());
  const _draftMap = () => (root.__cadModDraftState = root.__cadModDraftState || new Map());
  const _delMap = () => (root.__cadModPartyDeleteState = root.__cadModPartyDeleteState || new Map());
  const _sendLock = () => (root.__cadModSendingSet = root.__cadModSendingSet || new Set());
  const _doRender = () => (typeof root.render === "function" ? root.render : root.__commencysRenderAdmin)?.();

  async function _archiveCardFromDisplay(id) {
    const card = root.document?.querySelector?.(`.account-card[data-id="${id}"]`);
    if (card) {
      card.classList?.add?.("cad-card-fade-slide-right");
      const waits = (typeof card.getAnimations === "function" ? card.getAnimations() : []).map((a) => a.finished);
      await Promise.race([...(waits.length ? waits : [new Promise((r) => setTimeout(r, 260))]), new Promise((r) => setTimeout(r, 320))]);
    }
    root.expandedReportedAccountIds?.delete?.(id);
    _recMap().delete(id);
    _draftMap().delete(id);
    _sendLock().delete(id);
    root.eventBus?.dismissReportedAccountLocal?.(id);
    try { await root.ApiBridge?.hideReportedAccount?.(id); } catch (err) {
      root.showToast?.(`Gagal mengarsipkan tampilan: ${err?.detail || err?.message || "HTTP error"}`, "error");
      await root.CadTelemetryBridge?.fetchReportedAccounts?.();
    }
    _doRender();
  }

  async function _executePartyDelete(reportId, role, userId) {
    _delMap().set(`${reportId}:${role}`, "deleting");
    _doRender();
    try {
      const res = await root.ApiBridge?.deleteUser?.(userId, true);
      await root.CadVoiceCall?.endCallsForUser?.(userId);
      root.CadDirectMessageBindings?.clearDirectMessageIfUser?.(userId);
      const purges = Array.isArray(res?.purged_incident_ids) ? res.purged_incident_ids : [];
      if (purges.length && root.CadReporterDeleteAction?.fadeOutAndRemoveTickets) {
        await root.CadReporterDeleteAction.fadeOutAndRemoveTickets(purges);
      }
      _delMap().delete(`${reportId}:${role}`);
      root.showToast?.("Akun pengguna dan data terkait berhasil dihapus permanen.", "success");
      await Promise.allSettled([
        root.hydrateIncidentsFromApi?.(), root.hydrateAuditLogsFromApi?.(),
        root.CadTelemetryBridge?.fetchTelemetry?.(), root.CadTelemetryBridge?.fetchReportedAccounts?.(),
        root.CadFindUserBindings?.fetchAdminUsers?.(),
      ]);
      _doRender();
    } catch (err) {
      _delMap().delete(`${reportId}:${role}`);
      _doRender();
      root.showToast?.(`Gagal menghapus akun: ${err?.detail || err?.message || "HTTP error"}`, "error");
    }
  }

  function _updateRecipientDom(id, nextRole) {
    const d = root.document;
    if (!d) return;
    for (const b of d.querySelectorAll(`.btn-select-report-recipient[data-id="${id}"]`)) {
      const match = b.getAttribute("data-recipient") === nextRole;
      b.classList?.toggle?.("is-selected", match);
      b.classList?.toggle?.("is-dimmed", !match);
      b.setAttribute?.("aria-pressed", match ? "true" : "false");
    }
    for (const env of d.querySelectorAll(`.btn-send-report-response[data-id="${id}"]`)) {
      env.disabled = !nextRole;
      if (nextRole) env.removeAttribute?.("aria-disabled"); else env.setAttribute?.("aria-disabled", "true");
      env.classList?.toggle?.("is-dimmed", !nextRole);
    }
  }

  function _bindAccordionAndArchive(d) {
    for (const h of d.querySelectorAll(".account-toggle-header")) {
      h.onclick = () => {
        const id = h.getAttribute("data-toggle-account-id");
        if (!id) return;
        if (root.CadMotion?.toggleExclusiveAccordion) {
          return root.CadMotion.toggleExclusiveAccordion(id, root.expandedReportedAccountIds, "report", _doRender);
        }
        if (root.expandedReportedAccountIds?.has?.(id)) root.expandedReportedAccountIds.delete(id);
        else root.expandedReportedAccountIds?.add?.(id);
        _doRender();
      };
    }
    for (const b of d.querySelectorAll(".btn-archive-report-card")) {
      b.onclick = async (e) => {
        e?.stopPropagation?.();
        const id = b.getAttribute("data-id");
        if (id) await _archiveCardFromDisplay(id);
      };
    }
  }

  function _bindDraftAndRecipient(d) {
    for (const ta of d.querySelectorAll(".input-admin-report-response")) {
      ta.oninput = (e) => {
        const rid = ta.getAttribute("data-id");
        const val = String(e.target?.value ?? "");
        if (rid) _draftMap().set(rid, val);
        const item = root.eventBus?.getReportedAccounts?.().find((a) => a.reportId === rid);
        if (item) item.adminResponse = val;
      };
    }
    for (const c of d.querySelectorAll(".btn-select-report-recipient")) {
      c.onclick = () => {
        const id = c.getAttribute("data-id");
        const rec = c.getAttribute("data-recipient");
        if (!id || !rec || c.disabled) return;
        const next = _recMap().get(id) === rec ? null : rec;
        if (next) _recMap().set(id, next);
        else _recMap().delete(id);
        _updateRecipientDom(id, next);
      };
    }
  }

  async function _handleSendReportResponse(d, btn) {
    const id = btn.getAttribute("data-id");
    const role = _recMap().get(id) || null;
    if (!id || _sendLock().has(id)) return;
    const item = root.eventBus?.getReportedAccounts?.().find((a) => a.reportId === id);
    if (!role) {
      root.showToast?.("Pilih ikon Reporter atau Reported sebelum mengirim.", "info");
      return;
    }
    const respText = String(_draftMap().has(id) ? _draftMap().get(id) : (item?.adminResponse || ""));
    if (!item || !respText.trim()) {
      if (item) root.showToast?.("Harap tuliskan respons admin sebelum mengirim.", "info");
      return;
    }
    _sendLock().add(id);
    btn.disabled = true;
    try {
      const res = await root.ActorBlockDialog?.applyModerationDecision?.(id, undefined, respText, { recipientRole: role, sendNotification: true });
      if (res?.ok) {
        _draftMap().set(id, "");
        _recMap().delete(id);
        const taEl = d.querySelector(`.input-admin-report-response[data-id="${id}"]`);
        if (taEl) taEl.value = "";
        _updateRecipientDom(id, null);
      }
    } finally {
      _sendLock().delete(id);
      _updateRecipientDom(id, _recMap().get(id) || null);
    }
  }

  function _bindSendResponseButtons(d) {
    for (const btn of d.querySelectorAll(".btn-send-report-response")) {
      btn.onclick = () => _handleSendReportResponse(d, btn);
    }
  }

  function _bindPartyCallButtons(d) {
    const callBtns = [...d.querySelectorAll(".btn-report-party-call"), ...d.querySelectorAll(".btn-report-party-video-call")];
    for (const cbtn of callBtns) {
      cbtn.onclick = async () => {
        if (cbtn.disabled) return;
        const rid = cbtn.getAttribute("data-id");
        const role = cbtn.getAttribute("data-party-role");
        const uid = cbtn.getAttribute("data-user-id");
        const mode = cbtn.getAttribute("data-call-mode") === "video" ? "video" : "voice";
        const item = root.eventBus?.getReportedAccounts?.().find((a) => a.reportId === rid);
        const party = role === "reporter" ? item?.reporterUser : item?.reportedUser;
        if (!uid || uid === "-") return;
        const name = party?.displayName || party?.username || "Pengguna";
        const avatarData = party?.avatarData || party?.avatar_data || null;
        const avatarColor = party?.avatarColor || party?.avatar_color || "#1d4ed8";
        const launcher = root.CadVoiceCall?.startAdminCall || root.CadVoiceCall?.startAdminVoiceCall;
        await launcher?.({
          incidentId: item?.incidentId || rid || "SYSTEM-MODERATION",
          inc: { reporterRef: uid, reporterName: name },
          resolved: { user_id: uid, display_name: name, avatar_data: avatarData, avatar_color: avatarColor, is_call_blocked: false },
          mode,
          anchor: { type: "moderation", reportId: rid, partyRole: role, selector: `.cad-mod-party-card[data-report-id="${rid}"][data-party-role="${role}"]` },
        });
      };
    }
  }

  function _bindPartyDeleteButtons(d) {
    for (const db of d.querySelectorAll(".btn-report-party-delete")) {
      db.onclick = () => {
        const rid = db.getAttribute("data-id");
        const role = db.getAttribute("data-party-role");
        if (rid && role) { _delMap().set(`${rid}:${role}`, "confirm"); _doRender(); }
      };
    }
    for (const no of d.querySelectorAll(".btn-mod-cancel-delete-user")) {
      no.onclick = () => {
        _delMap().delete(`${no.getAttribute("data-id")}:${no.getAttribute("data-party-role")}`);
        _doRender();
      };
    }
    for (const yes of d.querySelectorAll(".btn-mod-confirm-delete-user")) {
      yes.onclick = async () => {
        const rid = yes.getAttribute("data-id");
        const role = yes.getAttribute("data-party-role");
        const uid = yes.getAttribute("data-user-id");
        if (rid && role && uid) await _executePartyDelete(rid, role, uid);
      };
    }
  }

  function bindReportedAccountEvents() {
    const d = root.document;
    if (!d) return;
    _bindAccordionAndArchive(d);
    _bindDraftAndRecipient(d);
    _bindSendResponseButtons(d);
    _bindPartyCallButtons(d);
    _bindPartyDeleteButtons(d);
  }

  root.CadModerationBindings = { bindReportedAccountEvents };
  if (typeof module !== "undefined" && module.exports) module.exports = root.CadModerationBindings;
})(typeof globalThis !== "undefined" ? globalThis : window);
