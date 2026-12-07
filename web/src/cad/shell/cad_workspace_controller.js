/** CAD Workspace Controller (Filter/Selection/Incremental DOM Update/Keyboard Wiring). */
let _cadCountRaf = null, _cadLastQueueCount = null;

function _syncQueueCountAnimation(targetCount) {
  if (typeof document === "undefined") return;
  const el = document.getElementById("cad-queue-count-value");
  if (!el) return;
  const toVal = Math.max(0, Math.round(Number(targetCount) || 0));
  const fromVal = _cadLastQueueCount === null ? 0 : _cadLastQueueCount;
  if (_cadCountRaf && typeof cancelAnimationFrame === "function") { cancelAnimationFrame(_cadCountRaf); _cadCountRaf = null; }
  const reduceMotion = typeof window !== "undefined" && Boolean(window.matchMedia?.("(prefers-reduced-motion: reduce)")?.matches);
  if (reduceMotion || fromVal === toVal || typeof requestAnimationFrame !== "function") {
    _cadLastQueueCount = toVal;
    el.textContent = String(toVal);
    return;
  }
  const duration = 520, startTs = (typeof performance !== "undefined" && performance.now) ? performance.now() : Date.now();
  el.textContent = String(fromVal);
  const step = (now) => {
    const t = Math.min(1, Math.max(0, (now - startTs) / duration));
    const cur = Math.round(fromVal + (toVal - fromVal) * (1 - Math.pow(1 - t, 3)));
    _cadLastQueueCount = cur;
    if (el.isConnected) el.textContent = String(cur);
    if (t < 1 && el.isConnected) _cadCountRaf = requestAnimationFrame(step);
    else { _cadLastQueueCount = toVal; _cadCountRaf = null; if (el.isConnected) el.textContent = String(toVal); }
  };
  _cadCountRaf = requestAnimationFrame(step);
}

function _setHtmlIfChanged(el, nextHtml) {
  if (!el || el.__cadLastHtml === nextHtml) return false;
  el.__cadLastHtml = nextHtml;
  el.innerHTML = nextHtml;
  return true;
}

function _captureFocusState() {
  const activeEl = document.activeElement;
  return {
    focusId: activeEl?.id || "",
    selStart: typeof activeEl?.selectionStart === "number" ? activeEl.selectionStart : null,
    selEnd: typeof activeEl?.selectionEnd === "number" ? activeEl.selectionEnd : null,
  };
}

function _restoreFocusState(focus, changed) {
  if (!focus.focusId || !changed) return;
  const restored = document.getElementById(focus.focusId);
  if (!restored?.focus) return;
  restored.focus({ preventScroll: true });
  if (focus.selStart !== null && restored.setSelectionRange) {
    restored.setSelectionRange(focus.selStart, focus.selEnd ?? focus.selStart);
  }
}

function _refreshAirtimeNodes() {
  if (typeof document === "undefined" || typeof formatAirtimeDuration !== "function") return;
  const nowMs = Date.now();
  for (const el of document.querySelectorAll(".cad-airtime-value[data-airtime-start]")) {
    const next = formatAirtimeDuration(el.dataset.airtimeStart || "", nowMs, el.dataset.airtimeEnd || "");
    if (el.textContent !== next) el.textContent = next;
  }
}

function _startAirtimeTicker() {
  if (typeof window === "undefined") return;
  if (window.__commencysAirtimeTimer) clearInterval(window.__commencysAirtimeTimer);
  window.__commencysAirtimeTimer = setInterval(_refreshAirtimeNodes, 1000);
  window.__commencysAirtimeTimer.unref?.();
}

function _syncMapAfterDomPatch(queueChanged, selected, options) {
  if ((queueChanged || options.focusLocation || options.panToSelected) && adminMap?.invalidateSize) {
    if (typeof requestAnimationFrame === "function") requestAnimationFrame(() => adminMap.invalidateSize({ pan: false }));
    else adminMap.invalidateSize({ pan: false });
  }
  if (options.focusLocation && typeof focusLocationOnMap === "function") focusLocationOnMap(options.focusLocation);
  else if (options.panToSelected && selected && adminMap) adminMap.panTo([selected.lat, selected.lng], { animate: true });
}

const _DRAFT_SELECTOR = ".input-new-level, .input-level-reason, .input-new-status, .input-status-reason";

function _captureInlineFormDrafts() {
  const drafts = new Map();
  if (typeof document === "undefined") return drafts;
  for (const el of document.querySelectorAll(_DRAFT_SELECTOR)) {
    if (el.id) drafts.set(el.id, el.value);
  }
  return drafts;
}

function _restoreInlineFormDrafts(drafts) {
  if (!drafts || drafts.size === 0 || typeof document === "undefined") return;
  for (const [id, val] of drafts.entries()) {
    const el = document.getElementById(id);
    if (el && "value" in el && el.value !== val) el.value = val;
  }
}

function _updateIncrementalDom(data, options) {
  const { allIncidents, incidents, selected, auditLogs } = data;
  const focus = _captureFocusState();
  const inlineDrafts = _captureInlineFormDrafts();
  const prevQueueScrollTop = document.getElementById("queue-list")?.scrollTop || 0;
  const detailCol = document.getElementById("cad-detail-column");
  const prevDetailScrollTop = detailCol?.scrollTop || 0;
  const c1 = _setHtmlIfChanged(document.getElementById("cad-header-ribbon-container"), renderHeaderRibbon(data.operatorDisplayName));
  const c2 = _setHtmlIfChanged(document.getElementById("cad-queue-column"), renderQueueColumn(incidents, selected, allIncidents));
  const c3 = _setHtmlIfChanged(detailCol, getDetailColumnHtml(selected, auditLogs));
  const c4 = _setHtmlIfChanged(document.getElementById("cad-modal-container"), showTriageModal && selected ? renderTriageModal(selected) : "");
  if (c2) _restoreInlineFormDrafts(inlineDrafts);
  if (c2 && prevQueueScrollTop > 0) {
    const nextQl = document.getElementById("queue-list");
    if (nextQl) nextQl.scrollTop = prevQueueScrollTop;
  }
  if (c3 && detailCol && prevDetailScrollTop > 0) detailCol.scrollTop = prevDetailScrollTop;
  const anyChanged = c1 || c2 || c3 || c4;
  if (c2) _syncQueueCountAnimation(incidents.length);
  updateAdminMapMarkers(incidents, selected);
  _syncMapAfterDomPatch(c2, selected, options);
  if (anyChanged) bindEvents(selected);
  window.CadMotion?.flushPendingReveals?.();
  if (c2) _refreshAirtimeNodes();
  _restoreFocusState(focus, anyChanged);
}

function _buildWorkspaceRenderData(getFiltered, getSelected) {
  const allIncidents = eventBus.getIncidents();
  const incidents = getFiltered();
  const selected = getSelected();
  const rawLogs = eventBus.getAuditLogs();
  const auditFilters = window.CommensysTopology?.state?.auditFilters;
  const hasLogFilter = Boolean((auditFilters?.q || "").trim() || auditFilters?.year);
  const auditLogs = (hasLogFilter ? rawLogs : rawLogs.slice(-8)).slice().reverse();
  const operatorDisplayName = formatShortName(eventBus.getOperator()?.name || "Admin Console");
  return { allIncidents, incidents, selected, auditLogs, operatorDisplayName };
}

function _bindWorkspaceKeydown(getFiltered) {
  if (window.__commencysKeydownHandler) window.removeEventListener("keydown", window.__commencysKeydownHandler);
  window.__commencysKeydownHandler = (e) => window.CadQueueController.handleQueueKeyDown(e, {
    getFiltered,
    getSelectedId: () => selectedIncidentId,
    setLevelFilter: (v) => { activeLevelFilter = v; },
    selectById: (id) => {
      selectedIncidentId = id;
      const wasOpen = expandedTicketIds.has(id);
      for (const other of [...expandedTicketIds]) {
        if (other !== id) expandedTicketIds.delete(other);
      }
      if (!wasOpen) window.CadMotion?.markOpen?.(`ticket:${id}`);
      expandedTicketIds.add(id);
      render({ panToSelected: true });
    },
    openTriageModal: () => { showTriageModal = true; render(); },
    onEscape: () => {
      if (showTriageModal) { showTriageModal = false; render(); }
      else if (activeCartesianIncidentId) { activeCartesianIncidentId = null; render(); }
    },
    render,
  });
  window.addEventListener("keydown", window.__commencysKeydownHandler);
}

function initAdminWorkspace(targetContainer) {
  container = targetContainer; selectedIncidentId = null; activeStatusFilter = "all"; activeLevelFilter = "all";
  searchQuery = ""; adminMap = null; activeCartesianIncidentId = null; showTriageModal = false; _cadLastQueueCount = null;

  const getFiltered = () => window.CadQueueController.filterIncidents(eventBus.getIncidents(), { statusFilter: activeStatusFilter, levelFilter: activeLevelFilter, query: searchQuery });
  const getSelected = () => {
    const filtered = getFiltered();
    if (!filtered.length) return null;
    const found = filtered.find((i) => i.id === selectedIncidentId);
    if (found) return found;
    selectedIncidentId = filtered[0].id;
    return filtered[0];
  };

  render = function (options = {}) {
    const data = _buildWorkspaceRenderData(getFiltered, getSelected);
    const mapEl = document.getElementById("admin-leaflet-map");
    if (!adminMap || !mapEl) { renderInitialShell(data); _syncQueueCountAnimation(data.incidents.length); }
    else _updateIncrementalDom(data, options);
  };

  _bindWorkspaceKeydown(getFiltered);
  window.__commencysRenderAdmin = render;
  render();
  _startAirtimeTicker();
}

if (typeof window !== "undefined") window.initAdminWorkspace = initAdminWorkspace;
