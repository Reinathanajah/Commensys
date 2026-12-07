/** Admin CAD Ticket Volunteers Live Hydration, Inline Account Box Slide, Call & Delete Bindings. */
(function (root) {
  const _inflight = new Map();
  const STALE_MS = 5000;

  function _cacheMap() {
    if (!(root.ticketParticipantsCache instanceof Map)) root.ticketParticipantsCache = new Map();
    return root.ticketParticipantsCache;
  }

  function _selectedMap() {
    if (!(root.selectedTicketVolunteerMap instanceof Map)) root.selectedTicketVolunteerMap = new Map();
    return root.selectedTicketVolunteerMap;
  }

  function _deleteMap() {
    if (!(root.ticketVolunteerDeleteState instanceof Map)) root.ticketVolunteerDeleteState = new Map();
    return root.ticketVolunteerDeleteState;
  }

  function _slideMap() {
    if (!(root.__cadVolSlideDir instanceof Map)) root.__cadVolSlideDir = new Map();
    return root.__cadVolSlideDir;
  }

  function _lastProfileMap() {
    if (!(root.__cadVolLastProfile instanceof Map)) root.__cadVolLastProfile = new Map();
    return root.__cadVolLastProfile;
  }

  function _volUid(v) {
    return String(v?.user_id || v?.userId || v?.id || "").trim();
  }

  function _findVolunteer(ticketId, userId) {
    const list = _cacheMap().get(ticketId)?.data?.volunteers;
    if (!Array.isArray(list)) return null;
    return list.find((v) => _volUid(v) === String(userId || "").trim()) || null;
  }

  function _settleVolSlideStages(scopeRoot) {
    for (const stage of scopeRoot?.querySelectorAll?.(".cad-vol-slide-stage[data-slide-dir]") || []) {
      const tid = stage.getAttribute("data-vol-ticket-id");
      const dir = stage.getAttribute("data-slide-dir");
      if (!tid || !dir) continue;
      const track = stage.querySelector?.(".cad-vol-slide-track");
      const finish = () => {
        stage.classList?.add?.("is-settled");
        stage.setAttribute?.("data-slide-dir", "");
        _slideMap().delete(tid);
        if (dir === "close" && !_selectedMap().get(tid)) _lastProfileMap().delete(tid);
      };
      const anims = typeof track?.getAnimations === "function" ? track.getAnimations() : [];
      if (!anims.length) finish();
      else track.addEventListener("animationend", finish, { once: true });
    }
  }

  function patchTicketVolunteersBox(ticketId, focusSel = null) {
    const doc = root.document;
    const box = doc?.querySelector?.(`.cad-ticket-volunteers-box[data-ticket-id="${ticketId}"]`);
    const inc = root.eventBus?.getIncident?.(ticketId);
    const renderer = root.CadTicketVolunteersSection?.renderTicketVolunteersInner;
    if (!box || !inc || typeof renderer !== "function") return;
    const prevScroll = box.querySelector?.(".cad-vol-scroll-bounds")?.scrollTop || 0;
    box.innerHTML = renderer(inc);
    const nextScroll = box.querySelector?.(".cad-vol-scroll-bounds");
    if (nextScroll && prevScroll > 0) nextScroll.scrollTop = prevScroll;
    _bindBoxInteractions(box);
    if (focusSel) box.querySelector?.(focusSel)?.focus?.({ preventScroll: true });
  }

  async function refreshTicketParticipants(ticketId, { force = false } = {}) {
    const tid = String(ticketId || "").trim();
    if (!tid || !root.ApiBridge?.fetchIncidentParticipants) return null;
    const prev = _cacheMap().get(tid);
    if (!force && prev && !prev.loading && prev.data && (Date.now() - (prev.fetchedAt || 0) < STALE_MS)) {
      return prev.data;
    }
    if (_inflight.has(tid)) return _inflight.get(tid);
    if (!prev?.data) {
      _cacheMap().set(tid, { loading: true, fetchedAt: 0, data: null });
      patchTicketVolunteersBox(tid);
    }
    const req = root.ApiBridge.fetchIncidentParticipants(tid)
      .then((data) => {
        const volunteers = Array.isArray(data?.volunteers) ? data.volunteers : [];
        _cacheMap().set(tid, { loading: false, fetchedAt: Date.now(), data: { ...(data || {}), volunteers } });
        const curSel = _selectedMap().get(tid);
        if (curSel && !volunteers.some((v) => _volUid(v) === curSel)) {
          _selectedMap().delete(tid);
          _deleteMap().delete(`${tid}:${curSel}`);
        }
        patchTicketVolunteersBox(tid);
        return data;
      })
      .catch((err) => {
        const fallbackData = prev?.data || { volunteers: [], error: err?.message || "HTTP error" };
        _cacheMap().set(tid, { loading: false, fetchedAt: Date.now(), data: fallbackData });
        patchTicketVolunteersBox(tid);
        return null;
      })
      .finally(() => {
        _inflight.delete(tid);
      });
    _inflight.set(tid, req);
    return req;
  }

  function refreshExpandedTicketParticipants(targetTicketId = null, opts = {}) {
    const expanded = root.expandedTicketIds;
    if (!expanded || typeof expanded[Symbol.iterator] !== "function") return;
    const ids = targetTicketId ? [String(targetTicketId)] : Array.from(expanded);
    for (const id of ids) {
      if (!expanded.has(id)) continue;
      const inc = root.eventBus?.getIncident?.(id);
      if (inc && root.CadTicketVolunteersSection?.isTicketBroadcastingOrBeyond?.(inc)) {
        void refreshTicketParticipants(id, opts);
      }
    }
  }

  function handleVolunteerLiveRemoval(userId) {
    const uid = String(userId || "").trim();
    if (!uid) return;
    for (const [tid, entry] of Array.from(_cacheMap().entries())) {
      if (!Array.isArray(entry?.data?.volunteers)) continue;
      const next = entry.data.volunteers.filter((v) => _volUid(v) !== uid);
      if (next.length !== entry.data.volunteers.length) {
        _cacheMap().set(tid, { ...entry, data: { ...entry.data, volunteers: next } });
        if (_selectedMap().get(tid) === uid) _selectedMap().delete(tid);
        _deleteMap().delete(`${tid}:${uid}`);
        patchTicketVolunteersBox(tid);
      }
    }
  }

  async function _startVolunteerCall(ticketId, userId, mode) {
    const vol = _findVolunteer(ticketId, userId) || {};
    const inc = root.eventBus?.getIncident?.(ticketId) || { id: ticketId };
    const name = vol.display_name || vol.displayName || vol.username || "Relawan";
    const launcher = root.CadVoiceCall?.startAdminCall || root.CadVoiceCall?.startAdminVoiceCall;
    if (typeof launcher !== "function") return;
    await launcher({
      incidentId: ticketId,
      inc: { ...inc, reporterRef: userId, reporterName: name },
      resolved: {
        user_id: userId,
        display_name: name,
        avatar_data: vol.avatar_data || vol.avatarData || null,
        avatar_color: vol.avatar_color || vol.avatarColor || "#1d4ed8",
        is_call_blocked: Boolean(vol.is_call_blocked || vol.isCallBlocked),
      },
      mode: mode === "video" ? "video" : "voice",
      anchor: { type: "ticket_volunteer", ticketId, userId },
    });
  }

  async function _executeVolunteerDelete(ticketId, userId) {
    const delKey = `${ticketId}:${userId}`;
    _deleteMap().set(delKey, "deleting");
    patchTicketVolunteersBox(ticketId);
    try {
      const res = await root.ApiBridge?.deleteUser?.(userId, true);
      await root.CadVoiceCall?.endCallsForUser?.(userId);
      root.CadDirectMessageBindings?.clearDirectMessageIfUser?.(userId);
      const purges = Array.isArray(res?.purged_incident_ids) ? res.purged_incident_ids : [];
      if (purges.length && root.CadReporterDeleteAction?.fadeOutAndRemoveTickets) {
        await root.CadReporterDeleteAction.fadeOutAndRemoveTickets(purges);
      }
      _deleteMap().delete(delKey);
      handleVolunteerLiveRemoval(userId);
      root.showToast?.("Akun relawan berhasil dihapus permanen.", "success");
      await Promise.allSettled([
        root.hydrateIncidentsFromApi?.(),
        root.hydrateAuditLogsFromApi?.(),
        root.CadTelemetryBridge?.fetchTelemetry?.(),
        root.CadTelemetryBridge?.fetchReportedAccounts?.(),
        root.CadFindUserBindings?.fetchAdminUsers?.(),
      ]);
      (typeof root.render === "function" ? root.render : root.__commencysRenderAdmin)?.();
    } catch (err) {
      _deleteMap().delete(delKey);
      patchTicketVolunteersBox(ticketId, ".btn-ticket-vol-delete");
      root.showToast?.(`Gagal menghapus akun: ${err?.detail || err?.message || "HTTP error"}`, "error");
    }
  }

  function _bindClick(scope, sel, fn) {
    for (const el of scope.querySelectorAll?.(sel) || []) {
      el.onclick = (e) => { e?.preventDefault?.(); e?.stopPropagation?.(); return fn(el); };
    }
  }

  function _bindBoxNavClicks(scopeRoot) {
    _bindClick(scopeRoot, ".btn-open-ticket-volunteer", (btn) => {
      const tid = btn.getAttribute("data-ticket-id"), uid = btn.getAttribute("data-user-id");
      if (!tid || !uid) return;
      const vol = _findVolunteer(tid, uid);
      if (vol) _lastProfileMap().set(tid, vol);
      _selectedMap().set(tid, uid);
      _deleteMap().delete(`${tid}:${uid}`);
      _slideMap().set(tid, "open");
      patchTicketVolunteersBox(tid, ".btn-close-ticket-volunteer-profile");
    });
    _bindClick(scopeRoot, ".btn-close-ticket-volunteer-profile", (btn) => {
      const tid = btn.getAttribute("data-ticket-id"), uid = btn.getAttribute("data-user-id");
      if (!tid) return;
      if (uid) {
        const vol = _findVolunteer(tid, uid);
        if (vol) _lastProfileMap().set(tid, vol);
        _deleteMap().delete(`${tid}:${uid}`);
      }
      _selectedMap().delete(tid);
      _slideMap().set(tid, "close");
      patchTicketVolunteersBox(tid);
    });
  }

  function _bindBoxActionClicks(scopeRoot) {
    for (const sel of [".btn-ticket-vol-call", ".btn-ticket-vol-video-call"]) {
      _bindClick(scopeRoot, sel, async (btn) => {
        if (btn.disabled) return;
        const tid = btn.getAttribute("data-ticket-id"), uid = btn.getAttribute("data-user-id");
        const mode = btn.getAttribute("data-call-mode") === "video" ? "video" : "voice";
        if (tid && uid) await _startVolunteerCall(tid, uid, mode);
      });
    }
    _bindClick(scopeRoot, ".btn-ticket-vol-delete", (btn) => {
      const tid = btn.getAttribute("data-ticket-id"), uid = btn.getAttribute("data-user-id");
      if (!tid || !uid || btn.disabled) return;
      _deleteMap().set(`${tid}:${uid}`, "confirm");
      patchTicketVolunteersBox(tid, ".btn-ticket-vol-cancel-delete");
    });
    _bindClick(scopeRoot, ".btn-ticket-vol-cancel-delete", (btn) => {
      const tid = btn.getAttribute("data-ticket-id"), uid = btn.getAttribute("data-user-id");
      if (!tid || !uid) return;
      _deleteMap().delete(`${tid}:${uid}`);
      patchTicketVolunteersBox(tid, ".btn-ticket-vol-delete");
    });
    _bindClick(scopeRoot, ".btn-ticket-vol-confirm-delete", async (btn) => {
      const tid = btn.getAttribute("data-ticket-id"), uid = btn.getAttribute("data-user-id");
      if (tid && uid && !btn.disabled) await _executeVolunteerDelete(tid, uid);
    });
  }

  function _bindBoxInteractions(scopeRoot) {
    if (!scopeRoot) return;
    _settleVolSlideStages(scopeRoot);
    _bindBoxNavClicks(scopeRoot);
    _bindBoxActionClicks(scopeRoot);
    root.CadDirectMessageBindings?.bindChatTriggers?.(scopeRoot);
  }

  function bindTicketVolunteersEvents() {
    const doc = root.document;
    if (!doc) return;
    _bindBoxInteractions(doc);
    for (const box of doc.querySelectorAll?.(".cad-ticket-volunteers-box[data-ticket-id]") || []) {
      const tid = box.getAttribute("data-ticket-id");
      if (tid) void refreshTicketParticipants(tid, { force: false });
    }
  }

  const api = {
    bindTicketVolunteersEvents,
    refreshTicketParticipants,
    refreshExpandedTicketParticipants,
    patchTicketVolunteersBox,
    handleVolunteerLiveRemoval,
  };
  root.CadTicketVolunteersBindings = api;
  root.bindTicketVolunteersEvents = bindTicketVolunteersEvents;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

