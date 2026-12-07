/** Admin CAD Direct Message Activation, Automated Right-Panel Scroll, Whitespace Blocker & Send Bindings. */
(function (root) {
  const MAX_LEN = 500;
  let _scrollRaf = null;
  let _arriveTimer = null;

  const _doRender = () => (typeof root.render === "function" ? root.render : root.__commencysRenderAdmin)?.();

  function _hasActiveTarget() {
    const t = root.adminDirectMessageTarget;
    return Boolean(t && String(t.userId || "").trim() && String(t.userId).trim() !== "-");
  }

  function _syncDirectMessageControlsDom(d, draft) {
    const active = _hasActiveTarget();
    const len = active ? draft.length : 0;
    const canSend = active && !root.adminDirectMessageSending && draft.trim().length > 0 && len <= MAX_LEN;
    const countEl = d.getElementById("cad-dm-char-count");
    if (countEl) {
      countEl.textContent = `${len}/${MAX_LEN}`;
      countEl.classList?.toggle?.("cad-stat-red", len >= MAX_LEN);
      countEl.classList?.toggle?.("text-[#dc2626]", len >= MAX_LEN);
      countEl.classList?.toggle?.("text-gray-500", len < MAX_LEN);
    }
    const sendBtn = d.getElementById("btn-send-admin-direct-message");
    if (sendBtn) {
      sendBtn.disabled = !canSend;
      sendBtn.classList?.toggle?.("is-dimmed", !canSend);
      if (canSend) sendBtn.removeAttribute?.("aria-disabled");
      else sendBtn.setAttribute?.("aria-disabled", "true");
    }
  }

  function _pulseArrivalHighlight(d) {
    const box = d?.querySelector?.("#cad-direct-message-section .cad-dm-box");
    if (!box) return;
    box.classList?.remove?.("is-dm-arrived");
    void box.offsetWidth;
    box.classList?.add?.("is-dm-arrived");
    if (_arriveTimer) clearTimeout(_arriveTimer);
    _arriveTimer = setTimeout(() => box.classList?.remove?.("is-dm-arrived"), 750);
  }

  function _focusDmTextarea(d) {
    const ta = d?.getElementById?.("input-admin-direct-message");
    if (ta && !ta.disabled) ta.focus?.({ preventScroll: true });
  }

  function animateScrollToDirectMessage(d = root.document) {
    if (!d) return;
    const section = d.getElementById?.("cad-direct-message-section");
    const col = d.getElementById?.("cad-detail-column");
    if (!section) return;
    if (_scrollRaf && typeof cancelAnimationFrame === "function") {
      cancelAnimationFrame(_scrollRaf);
      _scrollRaf = null;
    }
    const reduced = Boolean(root.matchMedia?.("(prefers-reduced-motion: reduce)")?.matches);
    const canCustomScroll = Boolean(col && typeof col.scrollTop === "number" && typeof col.getBoundingClientRect === "function" && typeof section.getBoundingClientRect === "function");
    if (!canCustomScroll) {
      section.scrollIntoView?.({ behavior: reduced ? "auto" : "smooth", block: "end" });
      _pulseArrivalHighlight(d);
      _focusDmTextarea(d);
      return;
    }
    const colRect = col.getBoundingClientRect();
    const secRect = section.getBoundingClientRect();
    const desiredOffset = (secRect.bottom - colRect.bottom) + 16;
    const maxScroll = Math.max(0, (col.scrollHeight || 0) - (col.clientHeight || 0));
    const fromTop = col.scrollTop;
    const toTop = Math.min(maxScroll, Math.max(0, fromTop + desiredOffset));
    if (reduced || typeof requestAnimationFrame !== "function" || Math.abs(toTop - fromTop) < 2) {
      col.scrollTop = toTop;
      _pulseArrivalHighlight(d);
      _focusDmTextarea(d);
      return;
    }
    const durMs = 420;
    const startTs = typeof performance !== "undefined" && performance.now ? performance.now() : Date.now();
    const step = (now) => {
      const t = Math.min(1, Math.max(0, (now - startTs) / durMs));
      const eased = 1 - Math.pow(1 - t, 3);
      col.scrollTop = fromTop + (toTop - fromTop) * eased;
      if (t < 1 && col.isConnected) {
        _scrollRaf = requestAnimationFrame(step);
      } else {
        col.scrollTop = toTop;
        _scrollRaf = null;
        _pulseArrivalHighlight(d);
        _focusDmTextarea(d);
      }
    };
    _scrollRaf = requestAnimationFrame(step);
  }

  function _patchDirectMessageSectionDom(d) {
    const existing = d?.getElementById?.("cad-direct-message-section");
    const renderer = root.CadDirectMessageView?.renderDirectMessageSection;
    if (!existing || typeof renderer !== "function") return false;
    const html = renderer();
    if (typeof existing.outerHTML === "string" && existing.parentNode) {
      existing.outerHTML = html;
      const col = d.getElementById?.("cad-detail-column");
      if (col) col.__cadLastHtml = null;
      _bindSectionControls(d);
      return true;
    }
    return false;
  }

  function activateDirectMessageTarget({ userId, displayName } = {}) {
    const uid = String(userId || "").trim();
    if (!uid || uid === "-") return false;
    const prevUid = String(root.adminDirectMessageTarget?.userId || "");
    const cleanName = String(displayName || uid).split("·")[0].trim() || "Pengguna";
    if (prevUid && prevUid !== uid) root.adminDirectMessageDraft = "";
    root.adminDirectMessageTarget = { userId: uid, displayName: cleanName };
    const d = root.document;
    if (d && !_patchDirectMessageSectionDom(d)) _doRender();
    animateScrollToDirectMessage(d);
    return true;
  }

  function clearDirectMessageIfUser(userId) {
    const uid = String(userId || "").trim();
    if (!uid || String(root.adminDirectMessageTarget?.userId || "") !== uid) return;
    root.adminDirectMessageTarget = null;
    root.adminDirectMessageDraft = "";
    const d = root.document;
    if (d) _patchDirectMessageSectionDom(d);
  }

  async function _handleSendDirectMessage(d) {
    if (root.adminDirectMessageSending || !_hasActiveTarget()) return;
    const target = root.adminDirectMessageTarget;
    const raw = String(root.adminDirectMessageDraft || "");
    const clean = raw.slice(0, MAX_LEN).trim();
    if (!clean) {
      root.showToast?.("Tuliskan pesan terlebih dahulu (tidak boleh hanya spasi).", "info");
      return;
    }
    root.adminDirectMessageSending = true;
    _syncDirectMessageControlsDom(d, raw.slice(0, MAX_LEN));
    try {
      await root.ApiBridge?.sendAdminDirectMessage?.({
        target_user_id: target.userId,
        message: clean,
      });
      root.adminDirectMessageDraft = "";
      const ta = d.getElementById("input-admin-direct-message");
      if (ta) ta.value = "";
      root.playConfirm?.();
      root.showToast?.(`Direct Message terkirim ke widget ${target.displayName}.`, "success");
      await Promise.allSettled([root.hydrateAuditLogsFromApi?.()]);
    } catch (err) {
      root.showToast?.(`Gagal mengirim Direct Message: ${err?.detail || err?.message || "HTTP error"}`, "error");
    } finally {
      root.adminDirectMessageSending = false;
      _syncDirectMessageControlsDom(d, String(root.adminDirectMessageDraft || ""));
    }
  }

  function _bindSectionControls(d) {
    const ta = d.getElementById("input-admin-direct-message");
    if (ta) {
      ta.oninput = (e) => {
        if (!_hasActiveTarget()) {
          ta.value = "";
          return;
        }
        let next = String(e.target?.value ?? "");
        if (next.length > MAX_LEN) {
          next = next.slice(0, MAX_LEN);
          ta.value = next;
        }
        root.adminDirectMessageDraft = next;
        _syncDirectMessageControlsDom(d, next);
      };
    }
    const sendBtn = d.getElementById("btn-send-admin-direct-message");
    if (sendBtn) {
      sendBtn.onclick = () => _handleSendDirectMessage(d);
    }
  }

  function bindChatTriggers(scopeRoot = root.document) {
    if (!scopeRoot) return;
    for (const btn of scopeRoot.querySelectorAll?.(".btn-open-direct-message") || []) {
      btn.onclick = (e) => {
        e?.preventDefault?.();
        e?.stopPropagation?.();
        if (btn.disabled) return;
        const userId = btn.getAttribute("data-user-id");
        const displayName = btn.getAttribute("data-display-name") || "";
        activateDirectMessageTarget({ userId, displayName });
      };
    }
  }

  function bindDirectMessageEvents() {
    const d = root.document;
    if (!d) return;
    bindChatTriggers(d);
    _bindSectionControls(d);
  }

  const api = {
    activateDirectMessageTarget,
    animateScrollToDirectMessage,
    clearDirectMessageIfUser,
    bindChatTriggers,
    bindDirectMessageEvents,
  };
  root.CadDirectMessageBindings = api;
  root.bindDirectMessageEvents = bindDirectMessageEvents;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);

