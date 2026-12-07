/** CAD Command Center Incident & Account Card Component Renderers. */
function _cadEsc(value) {
  return typeof escapeHtml === "function" ? escapeHtml(value) : String(value ?? "");
}

function _fallbackReporterName(rawRep) {
  if (typeof formatReporterNameWithoutRole === "function") return formatReporterNameWithoutRole(rawRep) || "Anonim";
  return String(rawRep).split("·")[0].trim() || "Anonim";
}

function _fallbackCategoryLabel(category) {
  if (typeof formatCategoryLabel === "function") return formatCategoryLabel(category);
  return String(category || "other").trim().replace(/^./, (c) => c.toUpperCase()) || "Other";
}

function _fallbackMaskedPhone(rawPhoneHint) {
  if (typeof formatMaskedReporterPhone === "function") return formatMaskedReporterPhone(rawPhoneHint);
  const trimmed = rawPhoneHint ? String(rawPhoneHint).trim() : "";
  return trimmed && /^\+?[\d ]+•{4,}$/.test(trimmed) ? trimmed : "-";
}

function _resolveCardsHelpers(inc) {
  const reporterName = _fallbackReporterName(inc.reporterName || "Anonim");
  const categoryLabel = _fallbackCategoryLabel(inc.category);
  const submissionTime = typeof formatSubmissionDateTime === "function"
    ? formatSubmissionDateTime(inc)
    : (inc.submissionDisplay || String(inc.timestamp || "").split("·")[0].trim());
  const airtimeRange = typeof resolveAirtimeRange === "function"
    ? resolveAirtimeRange(inc)
    : { startIso: String(inc.stageTimestamps?.broadcast || inc.broadcastAt || inc.createdAt || ""), endIso: "" };
  const airtimeText = typeof formatAirtimeDuration === "function"
    ? formatAirtimeDuration(airtimeRange.startIso, Date.now(), airtimeRange.endIso)
    : "00:00:00:00";
  const maskedContact = _fallbackMaskedPhone(inc.reporterPhoneMasked || inc.reporterPhone || inc.reporterContact || null);
  return { reporterName, categoryLabel, submissionTime, airtimeRange, airtimeText, maskedContact };
}

function renderTicketDropdownTable(inc, isEditingLevel, isEditingStatus, isEditingDbscan, allIncidents, isEditingPurge = false) {
  const statusMeta = formatStatusMeta(inc.status), levelLabel = getLevelLabel(inc.urgency);
  const { reporterName, categoryLabel, submissionTime, airtimeRange, airtimeText } = _resolveCardsHelpers(inc);
  const isProfileOpen = typeof reporterProfileTicketIds !== "undefined" && reporterProfileTicketIds.has(inc.id);
  const slideDir = typeof window !== "undefined" ? (window.__cadProfileSlideDir?.get?.(inc.id) || "") : "";
  const settledCls = slideDir ? "" : "is-settled";
  const cacheEntry = typeof reporterProfileCache !== "undefined" ? reporterProfileCache.get(inc.id) : null;
  const deleteState = typeof reporterProfileDeleteState !== "undefined" ? reporterProfileDeleteState.get(inc.id) : null;
  const profilePaneHtml = typeof renderReporterProfilePane === "function" ? renderReporterProfilePane(inc, cacheEntry, deleteState) : "";
  const darkRow = "cad-navy-surface text-white border-b cad-navy-border", darkLabel = "w-24 px-3 py-1.5 font-bold text-white border-r cad-navy-border whitespace-nowrap";
  const lightRow = "bg-white border-b border-gray-300", lightLabel = "w-24 px-3 py-1.5 font-bold text-gray-900 border-r border-gray-300 whitespace-nowrap";

  return `
    <div class="cad-ticket-slide-stage ${settledCls} border-t cad-navy-border bg-white font-['Inter',-apple-system,BlinkMacSystemFont,'Segoe_UI',sans-serif]" data-ticket-id="${_cadEsc(inc.id)}" data-profile-open="${isProfileOpen}" data-slide-dir="${_cadEsc(slideDir)}">
      <div class="cad-ticket-slide-track">
        <div class="cad-ticket-slide-pane cad-reporter-pane" data-ticket-id="${_cadEsc(inc.id)}"${!isProfileOpen ? ' inert aria-hidden="true"' : ""}>${profilePaneHtml}</div>
        <div class="cad-ticket-slide-pane cad-table-pane" data-ticket-id="${_cadEsc(inc.id)}"${isProfileOpen ? ' inert aria-hidden="true"' : ""}>
          <table class="w-full text-xs border-collapse">
            <tbody>
              <tr class="${lightRow}"><td class="${lightLabel}">Judul</td><td class="px-3 py-1.5 text-gray-800 font-normal">${_cadEsc(inc.title)}</td></tr>
              <tr class="${darkRow}"><td class="${darkLabel}">Pelapor</td><td class="px-3 py-1.5 text-white font-normal"><div class="flex items-center justify-between gap-2"><span class="min-w-0 truncate">${_cadEsc(reporterName)}</span><button type="button" class="btn-toggle-reporter-profile cad-icon-btn-dark p-1 text-white rounded cursor-pointer transition-transform active:scale-95 shrink-0" title="Lihat Profil Pelapor" aria-label="Lihat Profil Pelapor" aria-expanded="${isProfileOpen ? "true" : "false"}" data-id="${_cadEsc(inc.id)}">${iconSvg("User", "w-3.5 h-3.5 stroke-[1.75]")}</button></div></td></tr>
              <tr class="${lightRow}"><td class="${lightLabel}">Category</td><td class="px-3 py-1.5 text-gray-800 font-normal">${_cadEsc(categoryLabel)}</td></tr>
              <tr class="${lightRow}">
                <td class="${lightLabel}">Level</td>
                <td class="px-3 py-1.5 text-gray-800 font-normal"><div class="flex items-center justify-between"><span>${levelLabel}</span><button type="button" class="btn-toggle-edit-level p-1 text-gray-900 hover:text-black cursor-pointer transition-transform active:scale-95" title="Koreksi Level" data-id="${inc.id}">${iconSvg("Pencil", "w-3.5 h-3.5 stroke-[1.75]")}</button></div></td>
              </tr>
              ${isEditingLevel ? renderInlineLevelForm(inc, levelLabel) : ""}
              <tr class="${darkRow}">
                <td class="${darkLabel}">Lokasi</td>
                <td class="px-3 py-1.5 text-white font-normal"><div class="flex items-center justify-between gap-2"><span class="min-w-0">${_cadEsc(inc.locationName)}</span><button type="button" class="btn-locate-incident-map cad-icon-btn-dark p-1 text-white rounded cursor-pointer transition-transform active:scale-95 shrink-0" title="Arahkan Peta ke Lokasi Insiden" aria-label="Arahkan Peta ke Lokasi Insiden" data-id="${_cadEsc(inc.id)}">${iconSvg("MapPin", "w-3.5 h-3.5 stroke-[1.75]")}</button></div></td>
              </tr>
              <tr class="${lightRow}"><td class="${lightLabel}">Submission</td><td class="px-3 py-1.5 text-gray-800 font-normal">${_cadEsc(submissionTime)}</td></tr>
              <tr class="${darkRow}">
                <td class="${darkLabel}">Keterangan</td>
                <td class="px-3 py-1.5 text-white">${inc.clusterId ? `<div class="flex items-center justify-between"><span class="font-bold text-red-400">DBSCAN</span><button type="button" class="btn-toggle-edit-dbscan p-1 text-white hover:opacity-75 cursor-pointer transition-transform active:scale-95" title="Keterangan Klaster DBSCAN" data-id="${inc.id}"><img src="${iconTangan}" alt="DBSCAN" class="w-3.5 h-3.5 object-contain inline-block invert" /></button></div>` : `<span class="text-white font-normal">-</span>`}</td>
              </tr>
              ${isEditingDbscan && inc.clusterId ? renderInlineDbscanDropdown(inc, allIncidents) : ""}
              <tr class="${lightRow}">
                <td class="${lightLabel}">Status</td>
                <td class="px-3 py-1.5"><div class="flex items-center justify-between"><span class="${statusMeta.class}">${statusMeta.label}</span><button type="button" class="btn-toggle-edit-status p-1 text-gray-900 hover:text-black cursor-pointer transition-transform active:scale-95" title="Ubah Status" data-id="${inc.id}">${iconSvg("Pencil", "w-3.5 h-3.5 stroke-[1.75]")}</button></div></td>
              </tr>
              ${isEditingStatus ? renderInlineStatusForm(inc, statusMeta) : ""}
              <tr class="${darkRow}">
                <td class="${darkLabel}">Airtime</td>
                <td class="px-3 py-1.5 text-white font-normal"><span class="cad-airtime-value" style="font-variant-numeric: tabular-nums;" data-airtime-start="${_cadEsc(airtimeRange.startIso)}" data-airtime-end="${_cadEsc(airtimeRange.endIso)}">${_cadEsc(airtimeText)}</span></td>
              </tr>
              ${typeof renderInlinePurgeRow === "function" ? renderInlinePurgeRow(inc, isEditingPurge) : ""}
            </tbody>
          </table>
          ${typeof renderTicketVolunteersSection === "function" ? renderTicketVolunteersSection(inc) : ""}
        </div>
      </div>
    </div>
  `;
}

function renderTicketCard(inc, isSelected, isExpanded, isEditingLevel, isEditingStatus, isEditingDbscan, allIncidents, isEditingPurge = false) {
  const dotColor = getPriorityCircleColor(inc.urgency), isClustered = Boolean(inc && inc.clusterId);
  const dbscanPriority = isClustered ? (inc.clusterMeta?.primary_incident_id === inc.id ? "primary" : "duplicate") : "none";
  const cadClusterAttr = String(inc?.clusterId || "").replace(/["'&<>]/g, "");
  const activeBg = isSelected ? (isClustered ? "cad-navy-surface text-white cad-ticket-dbscan-selected" : "cad-navy-surface text-white") : (isClustered ? "cad-ticket-dbscan text-gray-900" : "bg-white hover:bg-gray-50");
  const idTextClass = isSelected ? "text-white" : "text-gray-900", chevronWrapClass = isSelected ? "text-white hover:text-zinc-200" : "text-gray-400 hover:text-gray-800";
  const rotateClass = isExpanded ? (isSelected ? "rotate-90 text-white" : "rotate-90 text-gray-900") : (isSelected ? "text-white" : "text-gray-400");
  const isLayaPending = String(inc?.triageStatus || "pending").toLowerCase() === "pending";
  const layaBufferPill = isLayaPending ? `<span data-card-laya-state="pending" class="cad-badge-pending inline-flex items-center gap-1 text-[10px] font-semibold px-1.5 py-0.5 rounded border"><span class="inline-block w-2.5 h-2.5 rounded-full border-2 border-white border-t-transparent animate-spin"></span><span>Laya...</span></span>` : "";
  const tKey = `ticket:${inc.id}`;
  const tOpen = (typeof window !== "undefined" && window.CadMotion?.initialOpenAttr?.(tKey, isExpanded)) || "true";
  const bodyHtml = isExpanded
    ? `<div class="cad-acc" data-acc-key="${_cadEsc(tKey)}" data-open="${tOpen}"><div class="cad-acc-inner">${renderTicketDropdownTable(inc, isEditingLevel, isEditingStatus, isEditingDbscan, allIncidents, isEditingPurge)}</div></div>`
    : "";
  return `
    <div data-id="${inc.id}" data-cad-surface="admin-queue" data-cad-dbscan-state="${isClustered ? "clustered" : "singleton"}" data-cad-dbscan-cluster="${cadClusterAttr}" data-cad-dbscan-priority="${dbscanPriority}" class="ticket-card incident-item border-b border-gray-200 bg-white">
      <div data-toggle-id="${inc.id}" class="ticket-toggle-header flex items-center justify-between px-3.5 py-2.5 cursor-pointer select-none transition-colors ${activeBg}">
        <div class="flex items-center gap-2.5 font-['Plus_Jakarta_Sans',sans-serif]">
          <span class="font-bold text-xs ${idTextClass} tracking-wider">${formatTicketId(inc.id)}</span>
          <span style="display:inline-block; width:13px; height:13px; border-radius:50%; background-color:${dotColor}; box-shadow:0 0 0 2px #ffffff, 0 0 0 3.5px #cbd5e1;" title="Level: ${getLevelLabel(inc.urgency)}"></span>
          ${layaBufferPill}
        </div>
        <div class="p-0.5 ${chevronWrapClass}"><svg class="w-3.5 h-3.5 transition-transform duration-200 ${rotateClass}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="m9 18 6-6-6-6"/></svg></div>
      </div>
      ${bodyHtml}
    </div>
  `;
}

const renderReportedAccountCard = (item, isExpanded) => window?.AccountModerationView?.renderReportedAccountCard?.(item, isExpanded) || "";
const renderReportedActionRow = (item) => window?.AccountModerationView?.renderReportedActionRow?.(item) || "";
const renderReporterResponseBox = (item) => window?.AccountModerationView?.renderReporterResponseBox?.(item) || "";

if (typeof window !== "undefined") {
  Object.assign(window, { renderTicketDropdownTable, renderTicketCard, renderReportedActionRow, renderReporterResponseBox, renderReportedAccountCard });
}
