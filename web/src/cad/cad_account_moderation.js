/**
 * CAD Command Center Account Moderation & Server Normalizer (< 90 LOC).
 */
function _deletedPartySide() {
  return {
    deleted: true, displayName: "-", username: "-", userId: "-", email: "-", phone: "-", joinedIn: "-",
    reportedCount: "-", reportedAccu: "-", respondedCount: "-", requestTicketCount: "-", volunteeringDoneCount: "-",
    isOnline: false, canDeleteUser: false, avatarData: null, avatarColor: "#94a3b8",
  };
}

function _firstNonEmpty(candidates, fallback) {
  for (const val of candidates) {
    if (val) return val;
  }
  return fallback;
}

function _countOrDash(v) {
  return v === "-" ? "-" : Number(v ?? 0);
}

function _normalizePartySide(raw, fallbackIdent, fallbackId) {
  if (raw?.deleted) return _deletedPartySide();
  const src = raw || {};
  return {
    deleted: false,
    displayName: _firstNonEmpty([src.displayName, src.display_name, src.username, fallbackIdent], "-"),
    username: _firstNonEmpty([src.username, src.display_name, fallbackIdent], "-"),
    userId: _firstNonEmpty([src.userId, src.id, fallbackId], "-"),
    email: src.email || null,
    phone: src.phone || null,
    joinedIn: _firstNonEmpty([src.joinedIn, src.joined_in], ""),
    reportedCount: _countOrDash(src.reportedCount),
    reportedAccu: _countOrDash(src.reportedAccu ?? src.reportedCount),
    respondedCount: _countOrDash(src.respondedCount),
    requestTicketCount: _countOrDash(src.requestTicketCount ?? src.request_ticket_count),
    volunteeringDoneCount: _countOrDash(src.volunteeringDoneCount ?? src.volunteering_done_count),
    isOnline: Boolean(src.isOnline ?? src.is_online),
    canDeleteUser: Boolean(src.canDeleteUser ?? (src.userId && src.userId !== "-")),
    avatarData: _firstNonEmpty([src.avatar_data, src.avatarData], null),
    avatarColor: _firstNonEmpty([src.avatar_color, src.avatarColor], "#94a3b8"),
  };
}

function normalizeReportedAccountRow(row) {
  if (!row || typeof row !== "object") return null;
  if (row.reportId && row.reportedUser) {
    return { ...row, dispatchedNotifications: Array.isArray(row.dispatchedNotifications) ? row.dispatchedNotifications : (Array.isArray(row.dispatched_notifications) ? row.dispatched_notifications : []) };
  }
  const tu = row.target_user || {};
  const ru = row.reporter_user || {};
  return {
    reportId: String(row.id || row.reportId || ""),
    status: row.status || "Pending",
    adminResponse: row.admin_response || row.adminResponse || "",
    incidentId: row.incident_id || null,
    dismissedByAdmin: Boolean(row.dismissed_by_admin ?? row.dismissedByAdmin),
    dispatchedNotifications: Array.isArray(row.dispatched_notifications) ? row.dispatched_notifications : (Array.isArray(row.dispatchedNotifications) ? row.dispatchedNotifications : []),
    reportedUser: { ..._normalizePartySide(tu, row.target_identifier, row.target_user_id), reportedReason: row.reason || "" },
    reporterUser: { ..._normalizePartySide(ru, row.reporter_user_id, row.reporter_user_id), reportNarrative: row.reason || "" },
  };
}

if (typeof EventBusService !== "undefined") {
  EventBusService.prototype.getReportedAccounts = function () {
    return [...this.reportedAccounts];
  };

  EventBusService.prototype.replaceReportedAccounts = function (rows) {
    this.reportedAccounts = (rows || []).map(normalizeReportedAccountRow).filter(Boolean);
    this.emit("REPORTED_ACCOUNTS_REPLACED", this.reportedAccounts);
  };

  EventBusService.prototype.upsertReportedAccountFromServer = function (row) {
    const mapped = normalizeReportedAccountRow(row);
    if (!mapped) return null;
    if (mapped.dismissedByAdmin) return this.dismissReportedAccountLocal(mapped.reportId);
    const idx = this.reportedAccounts.findIndex((a) => a.reportId === mapped.reportId);
    if (idx >= 0) this.reportedAccounts[idx] = mapped;
    else this.reportedAccounts.unshift(mapped);
    this.emit("REPORTED_ACCOUNT_UPDATED", mapped);
    return mapped;
  };

  EventBusService.prototype.reportAccount = function (targetIdOrName, reason, reporterName = "-") {
    const mapped = normalizeReportedAccountRow({
      id: `RPT-LOCAL-${this.reportedAccounts.length + 1}`,
      status: "Pending",
      reporter_user_id: reporterName,
      target_identifier: targetIdOrName,
      reason,
    });
    this.reportedAccounts.unshift(mapped);
    this.logAudit("PELAPOR", "LAPOR_AKUN", `Pelapor ${reporterName} melaporkan akun ${targetIdOrName}.`);
    this.emit("ACCOUNT_REPORTED", mapped);
    return mapped;
  };

  EventBusService.prototype.updateReportedAccountStatus = function (reportId, newStatus) {
    const item = this.reportedAccounts.find((a) => a.reportId === reportId);
    if (!item) return false;
    item.status = newStatus;
    this.logAudit("OPERATOR", "STATUS_AKUN", `Operator mengubah status laporan ${reportId} menjadi ${newStatus}.`);
    this.emit("REPORTED_ACCOUNT_UPDATED", item);
    return true;
  };

  EventBusService.prototype.sendAdminReportResponse = function (reportId, responseText) {
    const item = this.reportedAccounts.find((a) => a.reportId === reportId);
    if (!item) return false;
    item.adminResponse = responseText;
    this.logAudit("OPERATOR", "RESPON_AKUN", `Operator menyimpan respons laporan ${reportId}.`);
    this.emit("REPORTED_ACCOUNT_UPDATED", item);
    return true;
  };
  EventBusService.prototype.dismissReportedAccountLocal = function (reportId) {
    this.reportedAccounts = (this.reportedAccounts || []).filter((a) => a.reportId !== reportId);
    this.emit("REPORTED_ACCOUNTS_REPLACED", this.reportedAccounts);
    return true;
  };
}

if (typeof window !== "undefined") window.normalizeReportedAccountRow = normalizeReportedAccountRow;

