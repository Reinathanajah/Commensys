/**
 * Admin CAD Queue Filter & Keyboard Shortcut Controller.
 */
(function (root) {
  const isTerminal = (s) => s === "resolved" || s === "cancelled" || s === "closed";
  function filterIncidents(list, { statusFilter = "all", levelFilter = "all", query = "" } = {}) {
    let out = (Array.isArray(list) ? list : []).filter((i) => !i?.deduplicatedInto);
    if (statusFilter === "active") {
      out = out.filter((i) => !isTerminal(i.status));
    } else if (statusFilter === "archive") {
      out = out.filter((i) => isTerminal(i.status));
    }
    if (levelFilter !== "all") {
      out = out.filter((i) => isLevelMatching(i.urgency, levelFilter));
    }
    const q = String(query || "").trim().toLowerCase();
    if (q) {
      out = out.filter(
        (i) =>
          String(i.title || "").toLowerCase().includes(q) ||
          String(i.id || "").toLowerCase().includes(q) ||
          String(i.category || "").toLowerCase().includes(q) ||
          String(i.locationName || "").toLowerCase().includes(q) ||
          String(i.narrative || "").toLowerCase().includes(q),
      );
    }
    return out;
  }

  function handleQueueKeyDown(e, state) {
    const tag = e.target?.tagName;
    if (tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT") return;
    if (e.key === "Escape") return state.onEscape?.();
    if (e.key === "/" || (e.ctrlKey && e.key.toLowerCase() === "f")) {
      e.preventDefault();
      const input = document.getElementById("input-admin-search");
      input?.focus();
      input?.select();
      return;
    }
    const levelMap = { 1: "Emergency", 2: "Urgent", 3: "Moderate", 4: "Normal", 0: "all", a: "all" };
    const mappedLevel = levelMap[e.key.toLowerCase()];
    if (mappedLevel) {
      state.setLevelFilter(mappedLevel);
      state.render();
      return;
    }
    const items = state.getFiltered();
    if (!items.length) return;
    const idx = items.findIndex((i) => i.id === state.getSelectedId());
    if (e.key.toLowerCase() === "j" || e.key === "ArrowDown") {
      e.preventDefault();
      state.selectById(items[(idx + 1 + items.length) % items.length].id);
    } else if (e.key.toLowerCase() === "k" || e.key === "ArrowUp") {
      e.preventDefault();
      state.selectById(items[(idx - 1 + items.length) % items.length].id);
    } else if (e.key.toLowerCase() === "t") {
      state.openTriageModal();
    }
  }

  root.CadQueueController = { filterIncidents, handleQueueKeyDown };
  if (typeof module !== "undefined" && module.exports) {
    module.exports = { filterIncidents, handleQueueKeyDown };
  }
})(typeof globalThis !== "undefined" ? globalThis : window);
