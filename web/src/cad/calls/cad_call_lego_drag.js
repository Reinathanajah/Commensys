/** Floating Surface Drag, Lego Snap-to-Group, & Long-Hold Tile Separation Controller. */
(function (root) {
  const HOLD_ARM_MS = 180;
  const HOLD_SEPARATE_MS = 550;
  const DRAG_MOVE_SLOP_PX = 8;

  function _clamp(val, min, max) {
    return Math.max(min, Math.min(max, val));
  }

  function _viewportBounds() {
    return { w: Number(root.innerWidth) || 1280, h: Number(root.innerHeight) || 800 };
  }

  function clampPosition(x, y, boxW, boxH) {
    const { w, h } = _viewportBounds();
    return {
      x: _clamp(Math.round(x), 12, Math.max(12, w - boxW - 12)),
      y: _clamp(Math.round(y), 12, Math.max(12, h - boxH - 12)),
    };
  }

  function _overlapArea(a, b) {
    const ox = Math.max(0, Math.min(a.right, b.right) - Math.max(a.left, b.left));
    const oy = Math.max(0, Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top));
    return ox * oy;
  }

  function findDropTargetEntity(dragEl, draggedEntityKey) {
    const d = root.document;
    if (!d || !dragEl || typeof dragEl.getBoundingClientRect !== "function") return null;
    const dragRect = dragEl.getBoundingClientRect();
    const dragArea = Math.max(1, dragRect.width * dragRect.height);
    let bestEl = null;
    let bestKey = null;
    let bestScore = 0;

    for (const candidate of d.querySelectorAll?.("[data-lego-entity]") || []) {
      const key = candidate.getAttribute("data-lego-entity");
      if (!key || key === draggedEntityKey || candidate === dragEl) continue;
      if (typeof candidate.getBoundingClientRect !== "function") continue;
      const rect = candidate.getBoundingClientRect();
      const area = _overlapArea(dragRect, rect);
      const minArea = Math.min(dragArea, Math.max(1, rect.width * rect.height));
      const ratio = area / minArea;
      if (ratio >= 0.18 && ratio > bestScore) {
        bestScore = ratio;
        bestEl = candidate;
        bestKey = key;
      }
    }
    return bestEl && bestKey ? { el: bestEl, entityKey: bestKey, score: bestScore } : null;
  }

  function _clearDropHighlights() {
    const d = root.document;
    if (!d) return;
    for (const el of d.querySelectorAll?.(".is-lego-drop-target") || []) {
      el.classList?.remove?.("is-lego-drop-target");
    }
  }

  function _isInteractiveChild(target) {
    if (!target || typeof target.closest !== "function") return false;
    return Boolean(target.closest("button, input, textarea, select, a"));
  }

  function _startFloatingDrag(cardEl, entityKey, startClientX, startClientY, handlers) {
    const rect = cardEl.getBoundingClientRect?.() || { left: 24, top: 24, width: 324, height: 296 };
    const offsetX = startClientX - rect.left;
    const offsetY = startClientY - rect.top;
    let curX = rect.left;
    let curY = rect.top;
    let activeTarget = null;
    cardEl.classList?.add?.("is-dragging");

    const onMove = (mv) => {
      const cx = Number(mv.clientX) || 0;
      const cy = Number(mv.clientY) || 0;
      const next = clampPosition(cx - offsetX, cy - offsetY, rect.width || 324, rect.height || 296);
      curX = next.x;
      curY = next.y;
      cardEl.style.left = `${curX}px`;
      cardEl.style.top = `${curY}px`;
      _clearDropHighlights();
      activeTarget = findDropTargetEntity(cardEl, entityKey);
      if (activeTarget?.el) activeTarget.el.classList?.add?.("is-lego-drop-target");
    };

    const onUp = () => {
      cardEl.classList?.remove?.("is-dragging");
      _clearDropHighlights();
      root.removeEventListener?.("pointermove", onMove);
      root.removeEventListener?.("pointerup", onUp);
      root.removeEventListener?.("pointercancel", onUp);
      if (activeTarget?.entityKey) {
        handlers.onLegoDrop?.(entityKey, activeTarget.entityKey);
      } else {
        handlers.onMoveEntity?.(entityKey, curX, curY);
      }
    };

    root.addEventListener?.("pointermove", onMove);
    root.addEventListener?.("pointerup", onUp);
    root.addEventListener?.("pointercancel", onUp);
  }

  function _beginGroupTilePress(groupEl, tileEl, entityKey, callId, startX, startY, handlers) {
    let separated = false;
    let dragStarted = false;
    let lastX = startX;
    let lastY = startY;

    const cleanup = () => {
      clearTimeout(armTimer);
      clearTimeout(sepTimer);
      tileEl.classList?.remove?.("is-hold-separating");
      root.removeEventListener?.("pointermove", onMove);
      root.removeEventListener?.("pointerup", onUp);
      root.removeEventListener?.("pointercancel", onUp);
    };

    const armTimer = setTimeout(() => {
      if (!dragStarted && !separated) tileEl.classList?.add?.("is-hold-separating");
    }, HOLD_ARM_MS);

    const sepTimer = setTimeout(() => {
      if (dragStarted || separated) return;
      separated = true;
      cleanup();
      handlers.onUnplug?.(callId, { clientX: lastX, clientY: lastY, viaHold: true });
    }, HOLD_SEPARATE_MS);

    const onMove = (mv) => {
      lastX = Number(mv.clientX) || startX;
      lastY = Number(mv.clientY) || startY;
      if (Math.hypot(lastX - startX, lastY - startY) > DRAG_MOVE_SLOP_PX && !separated) {
        dragStarted = true;
        cleanup();
        _startFloatingDrag(groupEl, entityKey, startX, startY, handlers);
      }
    };

    const onUp = () => {
      cleanup();
    };

    root.addEventListener?.("pointermove", onMove);
    root.addEventListener?.("pointerup", onUp);
    root.addEventListener?.("pointercancel", onUp);
  }

  function bindFloatingDrag(cardEl, entityKey, handlers) {
    if (!cardEl || !entityKey || typeof cardEl.addEventListener !== "function") return;
    if (cardEl.__cadFloatDragBound) return;
    cardEl.__cadFloatDragBound = true;

    cardEl.addEventListener("pointerdown", (ev) => {
      if (ev.button !== undefined && ev.button !== 0) return;
      if (_isInteractiveChild(ev.target)) return;
      ev.preventDefault?.();
      const sx = Number(ev.clientX) || 0;
      const sy = Number(ev.clientY) || 0;
      if (entityKey.startsWith("group:")) {
        const tileEl = typeof ev.target?.closest === "function" ? ev.target.closest(".cad-lego-tile[data-call-id]") : null;
        const callId = tileEl?.getAttribute?.("data-call-id");
        if (tileEl && callId) {
          _beginGroupTilePress(cardEl, tileEl, entityKey, callId, sx, sy, handlers);
          return;
        }
      }
      _startFloatingDrag(cardEl, entityKey, sx, sy, handlers);
    });
  }

  const api = {
    HOLD_ARM_MS,
    HOLD_SEPARATE_MS,
    DRAG_MOVE_SLOP_PX,
    clampPosition,
    findDropTargetEntity,
    bindDockedHoldToPopOut: () => {},
    bindFloatingDrag,
  };
  root.CadCallLegoDrag = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);
