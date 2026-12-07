/** CAD Inline Reporter Profile Slide, Call & Delete Confirmation Bindings. */
(function (root) {
  function _slideMap() {
    if (!(root.__cadProfileSlideDir instanceof Map)) root.__cadProfileSlideDir = new Map();
    return root.__cadProfileSlideDir;
  }

  function _deleteHelper() {
    return root.CadReporterDeleteAction || {};
  }

  function _bindScopeClicks(scopeRoot, selector, onClick) {
    for (const btn of scopeRoot.querySelectorAll(selector)) {
      btn.onclick = (e) => {
        e.preventDefault();
        e.stopPropagation();
        return onClick(btn);
      };
    }
  }

  function _bindProfileCallButtons(scopeRoot) {
    for (const sel of [".btn-profile-call-reporter", ".btn-profile-video-call-reporter", ".btn-profile-call-text"]) {
      _bindScopeClicks(scopeRoot, sel, async (btn) => {
        const id = btn.getAttribute("data-id");
        const mode = btn.getAttribute("data-call-mode") === "video" ? "video" : "voice";
        if (id && !btn.disabled) await root.handleCadReporterCall?.(id, mode);
      });
    }
  }

  function _bindProfileDeleteButtons(scopeRoot) {
    const { patchReporterPane, executeReporterAccountDelete } = _deleteHelper();
    _bindScopeClicks(scopeRoot, ".btn-profile-delete-user", (btn) => {
      const id = btn.getAttribute("data-id");
      if (!id || btn.disabled) return;
      if (typeof reporterProfileDeleteState !== "undefined") reporterProfileDeleteState.set(id, "confirm");
      patchReporterPane?.(id, _bindProfilePaneActions, ".btn-cancel-delete-user");
    });
    _bindScopeClicks(scopeRoot, ".btn-cancel-delete-user", (btn) => {
      const id = btn.getAttribute("data-id");
      if (!id) return;
      if (typeof reporterProfileDeleteState !== "undefined") reporterProfileDeleteState.delete(id);
      patchReporterPane?.(id, _bindProfilePaneActions, ".btn-profile-delete-user");
    });
    _bindScopeClicks(scopeRoot, ".btn-confirm-delete-user", async (btn) => {
      const id = btn.getAttribute("data-id"), uid = btn.getAttribute("data-user-id");
      if (id && uid && !btn.disabled) await executeReporterAccountDelete?.(id, uid, _bindProfilePaneActions, _slideMap());
    });
  }

  function _bindProfilePaneActions(scopeRoot = root.document) {
    if (!scopeRoot) return;
    _bindScopeClicks(scopeRoot, ".btn-close-reporter-profile", (btn) => {
      const id = btn.getAttribute("data-id");
      if (!id) return;
      reporterProfileTicketIds?.delete?.(id);
      reporterProfileDeleteState?.delete?.(id);
      _slideMap().set(id, "close");
      (typeof render === "function" ? render : root.__commencysRenderAdmin)?.();
      root.document?.querySelector?.(`.btn-toggle-reporter-profile[data-id="${id}"]`)?.focus?.({ preventScroll: true });
    });
    _bindProfileCallButtons(scopeRoot);
    _bindProfileDeleteButtons(scopeRoot);
    root.CadDirectMessageBindings?.bindChatTriggers?.(scopeRoot);
  }

  function _settleSlideStages() {
    for (const stage of root.document?.querySelectorAll?.(".cad-ticket-slide-stage[data-slide-dir]") || []) {
      const id = stage.getAttribute("data-ticket-id"), dir = stage.getAttribute("data-slide-dir");
      if (!id || !dir) continue;
      const track = stage.querySelector(".cad-ticket-slide-track");
      const finish = () => { stage.classList.add("is-settled"); stage.setAttribute("data-slide-dir", ""); _slideMap().delete(id); };
      const anims = typeof track?.getAnimations === "function" ? track.getAnimations() : [];
      if (!anims.length) finish();
      else track.addEventListener("animationend", finish, { once: true });
    }
  }

  async function _loadReporterProfile(id) {
    if (!root.ApiBridge?.fetchReporterProfile) return;
    const { patchReporterPane } = _deleteHelper();
    try {
      const data = await root.ApiBridge.fetchReporterProfile(id);
      if (typeof reporterProfileCache !== "undefined") reporterProfileCache.set(id, { loading: false, data });
      const activeEl = root.document?.activeElement;
      const pane = root.document?.querySelector?.(`.cad-reporter-pane[data-ticket-id="${id}"]`);
      const hadCloseFocus = Boolean(pane && typeof pane.contains === "function" && pane.contains(activeEl));
      patchReporterPane?.(id, _bindProfilePaneActions, hadCloseFocus ? ".btn-close-reporter-profile" : null);
    } catch (err) {
      if (typeof reporterProfileCache !== "undefined") reporterProfileCache.set(id, { loading: false, data: { error: err?.message } });
      root.showToast?.(`Gagal memuat profil pelapor: ${err?.detail || err?.message || "HTTP error"}`, "error");
    }
  }

  function bindReporterProfileEvents() {
    if (!root.document) return;
    _settleSlideStages();
    for (const btn of root.document.querySelectorAll(".btn-toggle-reporter-profile")) {
      btn.onclick = (e) => {
        e.preventDefault(); e.stopPropagation();
        const id = btn.getAttribute("data-id");
        if (!id) return;
        const prev = typeof reporterProfileCache !== "undefined" ? reporterProfileCache.get(id) : null;
        reporterProfileTicketIds?.add?.(id);
        reporterProfileDeleteState?.delete?.(id);
        if (typeof reporterProfileCache !== "undefined" && !prev?.data) reporterProfileCache.set(id, { loading: true, data: null });
        _slideMap().set(id, "open");
        (typeof render === "function" ? render : root.__commencysRenderAdmin)?.();
        root.document?.querySelector?.(`.btn-close-reporter-profile[data-id="${id}"]`)?.focus?.({ preventScroll: true });
        void _loadReporterProfile(id);
      };
    }
    _bindProfilePaneActions(root.document);
  }

  root.bindReporterProfileEvents = bindReporterProfileEvents;
  if (typeof module !== "undefined" && module.exports) module.exports = { bindReporterProfileEvents, _loadReporterProfile };
})(typeof globalThis !== "undefined" ? globalThis : window);
