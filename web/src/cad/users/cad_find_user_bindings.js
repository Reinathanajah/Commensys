/** Admin CAD Find User Search, Directory Hydration, Direct Call & Blur Delete Bindings. */
(function (root) {
  const _doRender = () => (typeof root.render === "function" ? root.render : root.__commencysRenderAdmin)?.();

  function _delMap() {
    if (!(root.findUserDeleteState instanceof Map)) root.findUserDeleteState = new Map();
    return root.findUserDeleteState;
  }

  function _slideMap() {
    if (!(root.__cadFindUserSlideDir instanceof Map)) root.__cadFindUserSlideDir = new Map();
    return root.__cadFindUserSlideDir;
  }

  function _settleFindSlideStages(d) {
    for (const stage of d.querySelectorAll?.(".cad-find-user-slide-stage") || []) {
      if (stage.scrollLeft) stage.scrollLeft = 0;
    }
    for (const stage of d.querySelectorAll?.(".cad-find-user-slide-stage[data-slide-dir]") || []) {
      const uid = stage.getAttribute("data-find-stage-user-id");
      const dir = stage.getAttribute("data-slide-dir");
      if (!uid || !dir) continue;
      const track = stage.querySelector?.(".cad-find-user-slide-track");
      const finish = () => {
        stage.classList?.add?.("is-settled");
        stage.setAttribute?.("data-slide-dir", "");
        _slideMap().delete(uid);
        if (dir === "close" && root.selectedFindUserId !== uid) _doRender();
      };
      const anims = typeof track?.getAnimations === "function" ? track.getAnimations() : [];
      if (!anims.length) finish();
      else track.addEventListener("animationend", finish, { once: true });
    }
  }

  function _findUserById(uid) {
    const clean = String(uid || "").trim();
    const list = Array.isArray(root.findUserDirectory) ? root.findUserDirectory : [];
    return list.find((u) => String(u?.userId || u?.user_id || u?.id || "") === clean) || null;
  }

  async function fetchAdminUsers(apiBridge = root.ApiBridge, renderFn = _doRender) {
    if (!apiBridge?.fetchAdminUsers) return null;
    try {
      const rows = await apiBridge.fetchAdminUsers();
      if (Array.isArray(rows)) {
        root.findUserDirectory = rows;
        if (root.selectedFindUserId && !rows.some((u) => String(u?.userId || u?.user_id || u?.id || "") === String(root.selectedFindUserId))) {
          root.selectedFindUserId = null;
        }
        renderFn?.();
      }
      return rows;
    } catch (err) {
      if (err?.status === 401 || err?.status === 403) {
        root.findUserDirectory = [];
        root.selectedFindUserId = null;
        renderFn?.();
      }
      return null;
    }
  }

  async function _executeFindUserDelete(userId) {
    _delMap().set(userId, "deleting");
    _doRender();
    try {
      const res = await root.ApiBridge?.deleteUser?.(userId, true);
      await root.CadVoiceCall?.endCallsForUser?.(userId);
      root.CadDirectMessageBindings?.clearDirectMessageIfUser?.(userId);
      const purges = Array.isArray(res?.purged_incident_ids) ? res.purged_incident_ids : [];
      if (purges.length && root.CadReporterDeleteAction?.fadeOutAndRemoveTickets) {
        await root.CadReporterDeleteAction.fadeOutAndRemoveTickets(purges);
      }
      _delMap().delete(userId);
      if (root.selectedFindUserId === userId) root.selectedFindUserId = null;
      if (Array.isArray(root.findUserDirectory)) {
        root.findUserDirectory = root.findUserDirectory.filter((u) => String(u?.userId || u?.user_id || u?.id || "") !== userId);
      }
      root.showToast?.("Akun pengguna dan data terkait berhasil dihapus permanen.", "success");
      await Promise.allSettled([
        root.hydrateIncidentsFromApi?.(),
        root.hydrateAuditLogsFromApi?.(),
        root.CadTelemetryBridge?.fetchTelemetry?.(),
        root.CadTelemetryBridge?.fetchReportedAccounts?.(),
        fetchAdminUsers(),
      ]);
      _doRender();
    } catch (err) {
      _delMap().delete(userId);
      _doRender();
      root.showToast?.(`Gagal menghapus akun: ${err?.detail || err?.message || "HTTP error"}`, "error");
    }
  }

  function _bindSearchInput(d) {
    const searchInput = d.getElementById("input-find-user-search");
    if (!searchInput) return;
    searchInput.oninput = (e) => {
      root.findUserSearchQuery = String(e.target?.value ?? "");
      root.selectedFindUserId = null;
      const cursorPos = e.target?.selectionStart;
      _doRender();
      const restored = d.getElementById("input-find-user-search");
      if (restored) {
        restored.focus?.({ preventScroll: true });
        if (typeof cursorPos === "number" && restored.setSelectionRange) {
          restored.setSelectionRange(cursorPos, cursorPos);
        }
      }
    };
  }

  function _openProfile(uid) {
    if (!uid) return;
    const prev = root.selectedFindUserId;
    if (prev && prev !== uid) _slideMap().delete(prev);
    root.selectedFindUserId = uid;
    _delMap().delete(uid);
    _slideMap().set(uid, "open");
    _doRender();
    void fetchAdminUsers();
  }

  function _bindRowAndProfileNav(d) {
    for (const row of d.querySelectorAll(".cad-find-user-row")) {
      row.onclick = () => _openProfile(row.getAttribute("data-user-id"));
    }
    for (const btn of d.querySelectorAll(".btn-open-find-user-profile")) {
      btn.onclick = (e) => {
        e?.stopPropagation?.();
        _openProfile(btn.getAttribute("data-user-id"));
      };
    }
    for (const back of d.querySelectorAll(".btn-close-find-user-profile")) {
      back.onclick = (e) => {
        e?.stopPropagation?.();
        const uid = back.getAttribute("data-user-id");
        if (uid) {
          _delMap().delete(uid);
          _slideMap().set(uid, "close");
        }
        root.selectedFindUserId = null;
        _doRender();
      };
    }
  }

  function _bindProfileCallAndDelete(d) {
    const callBtns = [...d.querySelectorAll(".btn-find-user-call"), ...d.querySelectorAll(".btn-find-user-video-call")];
    for (const cbtn of callBtns) {
      cbtn.onclick = async (e) => {
        e?.stopPropagation?.();
        if (cbtn.disabled) return;
        const uid = cbtn.getAttribute("data-user-id");
        const mode = cbtn.getAttribute("data-call-mode") === "video" ? "video" : "voice";
        if (!uid) return;
        const user = _findUserById(uid);
        const name = user?.displayName || user?.display_name || user?.username || "Pengguna";
        const avatarData = user?.avatarData || user?.avatar_data || null;
        const avatarColor = user?.avatarColor || user?.avatar_color || "#1d4ed8";
        const launcher = root.CadVoiceCall?.startAdminCall || root.CadVoiceCall?.startAdminVoiceCall;
        await launcher?.({
          incidentId: "SYSTEM-DIRECTORY",
          inc: { reporterRef: uid, reporterName: name },
          resolved: { user_id: uid, display_name: name, avatar_data: avatarData, avatar_color: avatarColor, is_call_blocked: false },
          mode,
          anchor: { type: "find_user", userId: uid, selector: `[data-find-user-profile-id="${uid}"]` },
        });
      };
    }
    for (const db of d.querySelectorAll(".btn-find-user-delete")) {
      db.onclick = (e) => {
        e?.stopPropagation?.();
        const uid = db.getAttribute("data-user-id");
        if (uid && !db.disabled) {
          _delMap().set(uid, "confirm");
          _doRender();
        }
      };
    }
    for (const no of d.querySelectorAll(".btn-find-user-cancel-delete")) {
      no.onclick = (e) => {
        e?.stopPropagation?.();
        const uid = no.getAttribute("data-user-id");
        if (uid) _delMap().delete(uid);
        _doRender();
      };
    }
    for (const yes of d.querySelectorAll(".btn-find-user-confirm-delete")) {
      yes.onclick = async (e) => {
        e?.stopPropagation?.();
        const uid = yes.getAttribute("data-user-id");
        if (uid) await _executeFindUserDelete(uid);
      };
    }
  }

  function bindFindUserEvents() {
    const d = root.document;
    if (!d) return;
    _settleFindSlideStages(d);
    _bindSearchInput(d);
    _bindRowAndProfileNav(d);
    _bindProfileCallAndDelete(d);
  }

  const api = { fetchAdminUsers, bindFindUserEvents };
  root.CadFindUserBindings = api;
  root.bindFindUserEvents = bindFindUserEvents;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

