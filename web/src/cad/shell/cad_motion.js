/** Shared Graceful Scroll-Up / Scroll-Down Grid Accordion Motion Helpers for Admin CAD. */
(function (root) {
  const _pendingOpen = new Set();
  const _LOCK = new Set();

  function _reduced() {
    if (typeof document === "undefined" || typeof requestAnimationFrame !== "function") return true;
    return Boolean(root.matchMedia?.("(prefers-reduced-motion: reduce)")?.matches);
  }

  function _resolveEl(target) {
    if (!target || typeof document === "undefined") return null;
    return typeof target === "string" ? (document.querySelector?.(target) || null) : target;
  }

  function markOpen(key) {
    if (key && !_reduced()) _pendingOpen.add(String(key));
  }

  function initialOpenAttr(key, isExpanded = true) {
    if (!isExpanded) return "false";
    return _pendingOpen.has(String(key)) && !_reduced() ? "false" : "true";
  }

  function flushPendingReveals() {
    if (typeof document === "undefined") return;
    if (_reduced()) { _pendingOpen.clear(); return; }
    const els = [...(document.querySelectorAll?.("[data-acc-key]") || [])].filter((el) => _pendingOpen.has(el.getAttribute("data-acc-key") || ""));
    _pendingOpen.clear();
    if (!els.length) return;
    for (const el of els) void (typeof el.getBoundingClientRect === "function" ? el.getBoundingClientRect() : el.offsetHeight);
    requestAnimationFrame(() => {
      for (const el of els) {
        if (!el.isConnected) continue;
        el.setAttribute("data-open", "true");
        if (el.getAttribute("data-acc-key") === "queue") {
          const ql = document.getElementById("queue-list");
          if (ql) ql.scrollTop = 0;
        }
      }
    });
  }

  function collapseSelector(target, fallbackMs = 260) {
    const el = _resolveEl(target);
    if (!el || _reduced() || el.getAttribute("data-open") === "false" || !el.style || typeof el.addEventListener !== "function") {
      return Promise.resolve();
    }
    return new Promise((resolve) => {
      let done = false;
      const finish = () => { if (!done) { done = true; clearTimeout(t); el.removeEventListener("transitionend", onEnd); resolve(); } };
      const onEnd = (ev) => { if (ev.target === el && ev.propertyName === "grid-template-rows") finish(); };
      const t = setTimeout(finish, fallbackMs + 40);
      el.addEventListener("transitionend", onEnd);
      el.setAttribute("data-open", "false");
    });
  }

  async function withKeyLock(key, fn) {
    const k = String(key || "global");
    if (_LOCK.has(k)) return;
    _LOCK.add(k);
    try { await fn(); } finally { _LOCK.delete(k); }
  }

  async function toggleExclusiveAccordion(id, expandedSet, prefix, renderFn) {
    if (!id || !expandedSet) return;
    await withKeyLock(`${prefix}-acc`, async () => {
      if (expandedSet.has(id)) {
        await collapseSelector(`[data-acc-key="${prefix}:${id}"]`);
        expandedSet.delete(id);
      } else {
        for (const other of [...expandedSet]) {
          await collapseSelector(`[data-acc-key="${prefix}:${other}"]`);
          expandedSet.delete(other);
        }
        markOpen(`${prefix}:${id}`);
        expandedSet.add(id);
      }
      renderFn?.();
    });
  }

  root.CadMotion = { markOpen, initialOpenAttr, flushPendingReveals, collapseSelector, withKeyLock, toggleExclusiveAccordion };
  if (typeof module !== "undefined" && module.exports) module.exports = root.CadMotion;
})(typeof globalThis !== "undefined" ? globalThis : window);
