/** CAD Command Center Layout Shell Orchestrator (Telemetry via CadTelemetryBridge). */
function renderInitialShell(data) {
  const { incidents, selected, allIncidents, auditLogs, operatorDisplayName } = data;
  const modalHtml = showTriageModal && selected ? renderTriageModal(selected) : "";
  container.innerHTML = `
    <div class="cad-shell-root bg-white text-gray-900 flex flex-col font-logo select-text">
      <div id="cad-header-ribbon-container">${renderHeaderRibbon(operatorDisplayName)}</div>
      <div class="admin-workspace-grid flex-1 grid grid-cols-1 lg:grid-cols-12 gap-0 overflow-hidden">
        <aside id="cad-queue-column" aria-label="Antrean Insiden" class="lg:col-span-3 border-r border-gray-300 bg-white text-gray-900 flex flex-col overflow-hidden shadow-sm">
          ${renderQueueColumn(incidents, selected, allIncidents)}
        </aside>
        <main id="cad-map-column" aria-label="Peta Situasional" class="lg:col-span-5 border-r border-gray-300 relative flex flex-col bg-white overflow-hidden">
          <div id="admin-leaflet-map" class="w-full h-full flex-1"></div>
        </main>
        <section id="cad-detail-column" aria-label="Rincian Investigasi" class="lg:col-span-4 bg-white border-l border-gray-300 text-gray-900 flex flex-col overflow-y-auto p-4 space-y-4 font-['Inter',sans-serif]">
          ${getDetailColumnHtml(selected, auditLogs)}
        </section>
      </div>
      <div id="cad-modal-container">${modalHtml}</div>
    </div>
  `;
  bindEvents(selected);
  window.CadMotion?.flushPendingReveals?.();
  if (typeof setTimeout === "function") {
    setTimeout(() => initAdminMap(incidents, selected), 0);
  } else {
    initAdminMap(incidents, selected);
  }
}

function renderReportedAccountsSection() {
  const reports = eventBus.getReportedAccounts();
  return `
    <div class="space-y-2 pt-3 border-t border-gray-200">
      <div class="cad-strip-black cad-navy-surface text-white px-3.5 py-1.5 rounded-md flex items-center justify-between">
        <h4 class="font-['Plus_Jakarta_Sans',sans-serif] font-bold text-white text-sm tracking-tight text-left">Reported Account</h4>
      </div>
      <div class="space-y-2" id="reported-accounts-list">
        ${reports.map((item) => renderReportedAccountCard(item, expandedReportedAccountIds.has(item.reportId))).join("")}
      </div>
    </div>
  `;
}

function getDetailColumnHtml(selected, auditLogs) {
  const reportedSection = renderReportedAccountsSection();
  const findUserSection = typeof renderFindUserSection === "function" ? renderFindUserSection() : "";
  const broadcastSection = typeof renderBroadcastMessageSection === "function" ? renderBroadcastMessageSection() : "";
  const directMessageSection = typeof renderDirectMessageSection === "function" ? renderDirectMessageSection() : "";
  if (!selected) {
    return `<div class="text-gray-400 text-xs font-['Plus_Jakarta_Sans',sans-serif]">Pilih tiket untuk melihat detail investigasi.</div>${renderAuditTrail(auditLogs)}${reportedSection}${findUserSection}${broadcastSection}${directMessageSection}`;
  }
  return `${renderDetailPanel(selected)}${renderAuditTrail(auditLogs)}${reportedSection}${findUserSection}${broadcastSection}${directMessageSection}`;
}

if (typeof window !== "undefined") {
  window.renderInitialShell = renderInitialShell;
  window.renderReportedAccountsSection = renderReportedAccountsSection;
  window.getDetailColumnHtml = getDetailColumnHtml;
}
