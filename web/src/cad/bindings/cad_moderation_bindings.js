/** CAD Coordinate Cartesian Axis, Contact Unmask, Presence Hover & Account Moderation Bindings. */
function _setPresenceHover(activeEl, inactiveEl, entering) {
  for (const cls of ["opacity-0", "scale-95", "pointer-events-none"]) inactiveEl.classList.toggle(cls, entering);
  activeEl.classList.toggle("-translate-x-3", entering);
  const txt = activeEl.querySelector(".presence-text");
  if (!txt) return;
  for (const cls of ["max-w-0", "opacity-0"]) txt.classList.toggle(cls, !entering);
  for (const cls of ["max-w-[60px]", "opacity-100", "ml-2"]) txt.classList.toggle(cls, entering);
}

function setupPresenceHover(activeEl, inactiveEl) {
  activeEl.onmouseenter = () => _setPresenceHover(activeEl, inactiveEl, true);
  activeEl.onmouseleave = () => _setPresenceHover(activeEl, inactiveEl, false);
}

function bindPresenceHoverEvents() {
  const onEl = document.getElementById("presence-online-item"), offEl = document.getElementById("presence-offline-item");
  if (onEl && offEl) { setupPresenceHover(onEl, offEl); setupPresenceHover(offEl, onEl); }
}

function _setMapInteractive(enable) {
  if (!adminMap) return;
  for (const key of ["dragging", "scrollWheelZoom", "doubleClickZoom", "touchZoom"]) adminMap[key]?.[enable ? "enable" : "disable"]?.();
}

function bindCoordinateEvents(selected) {
  const btnToggle = document.getElementById("btn-toggle-cartesian-axis");
  if (!btnToggle || !selected) return;
  btnToggle.onclick = (e) => {
    e.stopPropagation();
    const id = btnToggle.getAttribute("data-id");
    if (activeCartesianIncidentId === id) {
      activeCartesianIncidentId = null; _setMapInteractive(true);
      showToast("Sumbu kartesius dinonaktifkan. Peta dapat di-scroll kembali.", "info");
    } else {
      activeCartesianIncidentId = id;
      if (adminMap) { adminMap.panTo([selected.lat, selected.lng], { animate: true }); _setMapInteractive(false); }
      showToast("Sumbu kartesius X-Y ditampilkan pada koordinat insiden.", "info");
    }
    render();
  };
}

const bindReportedAccountEvents = () => window.CadModerationBindings?.bindReportedAccountEvents?.();

async function _fetchAndCacheContact(id, reuseCache = false, opts = null) {
  const cache = typeof window !== "undefined" ? (window.__unmaskedContacts = window.__unmaskedContacts || new Map()) : null;
  const cached = reuseCache ? cache?.get?.(id) : null;
  if (cached?.reporter_phone) return cached;
  const revealed = await (typeof window !== "undefined" ? window.ApiBridge?.unmaskContact?.(id, opts) : null);
  if (revealed && cache) cache.set(id, revealed);
  return revealed || null;
}

function bindContactUnmaskEvents(selected) {
  const btn = document.getElementById("btn-toggle-unmask-contact");
  if (!btn || !selected) return;
  btn.onclick = async (e) => {
    e.stopPropagation();
    const id = btn.getAttribute("data-id");
    if (!id) return;
    if (!unmaskedContactTicketIds.has(id)) {
      try {
        await _fetchAndCacheContact(id);
        unmaskedContactTicketIds.add(id);
        playConfirm();
        showToast(`Kontak pelapor tiket ${formatTicketId(id)} dibuka (Audit Log).`, "info");
      } catch (err) { showToast(`Akses kontak ditolak: ${err?.detail || err?.message || "Admin auth required"}`, "error"); }
    } else {
      unmaskedContactTicketIds.delete(id);
      showToast(`Kontak pelapor tiket ${formatTicketId(id)} kembali disamarkan.`, "info");
    }
    render();
  };
}

const _callingReporterIds = new Set();

async function _resolveReporterForCall(id) {
  let resolved = typeof reporterProfileCache !== "undefined" ? reporterProfileCache.get?.(id)?.data : null;
  const hasRef = resolved && !resolved.error && (resolved.user_id || resolved.reporter_ref);
  if (!hasRef) {
    resolved = await window.ApiBridge?.fetchReporterProfile?.(id).catch((err) => {
      console.warn?.("[CADCall] Profile lookup failed:", err?.message || err);
      return null;
    });
  }
  if (!resolved && window.CommensysSecurity?.getSessionState?.()?.authenticated) {
    resolved = await _fetchAndCacheContact(id, false, { intent: "call" }).catch((err) => {
      console.warn?.("[CADCall] Contact lookup failed:", err?.message || err);
      return null;
    });
  }
  return resolved;
}

async function handleCadReporterCall(id, mediaMode = "voice") {
  const inc = typeof eventBus !== "undefined" ? eventBus.getIncident?.(id) : null;
  if (!id || _callingReporterIds.has(id) || inc?.isCallBlocked) return null;
  const mode = String(mediaMode || "voice").toLowerCase() === "video" ? "video" : "voice";
  _callingReporterIds.add(id);
  try {
    const resolved = await _resolveReporterForCall(id);
    if (resolved?.is_call_blocked) {
      showToast?.("Panggilan diblokir oleh pengaturan privasi pengguna.", "info");
      return { status: "blocked", feedbackMessage: "Panggilan diblokir." };
    }
    const launcher = window.CadVoiceCall?.startAdminCall || window.CadVoiceCall?.startAdminVoiceCall;
    const anchor = { type: "ticket", ticketId: id, selector: `.cad-reporter-pane[data-ticket-id="${id}"] .cad-reporter-drawer` };
    if (typeof launcher === "function") return await launcher({ incidentId: id, inc, resolved, mode, anchor });
    return { status: "missingCallEngine", feedbackMessage: "Modul panggilan CAD belum dimuat." };
  } catch (err) {
    const msg = err?.detail || err?.message || "Gagal memulai panggilan in-app";
    showToast?.(`Panggilan in-app gagal: ${msg}`, "error");
    return { status: "error", feedbackMessage: msg };
  } finally {
    _callingReporterIds.delete(id);
  }
}

const bindReporterCallEvents = () => {
  for (const btn of document.querySelectorAll(".btn-call-reporter")) {
    btn.onclick = async (e) => {
      e.stopPropagation();
      const id = btn.getAttribute("data-id");
      const mode = btn.getAttribute("data-call-mode") === "video" ? "video" : "voice";
      if (id) await handleCadReporterCall(id, mode);
    };
  }
};

if (typeof window !== "undefined") Object.assign(window, { setupPresenceHover, bindPresenceHoverEvents, bindCoordinateEvents, bindReportedAccountEvents, bindContactUnmaskEvents, bindReporterCallEvents, handleCadReporterCall });
