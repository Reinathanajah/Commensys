/**
 * Confirmation & Server Persistence Handler for Reported Account Moderation (< 80 LOC).
 */
(function (root) {
  function notify(msg, tone = "info") {
    root.showToast?.(msg, tone);
  }

  async function applyModerationDecision(reportId, status, adminResponse, { recipientRole = null, sendNotification = false, apiBridge = root.ApiBridge, bus = root.eventBus, renderFn = root.__commencysRenderAdmin } = {}) {
    if (!reportId) return { ok: false };
    if (status === "Suspended" && typeof root.confirm === "function") {
      const accepted = root.confirm(`Tangguhkan akun pada laporan ${reportId}? Akses login akun non-admin akan dinonaktifkan.`);
      if (!accepted) {
        renderFn?.();
        return { ok: false, cancelled: true };
      }
    }
    try {
      if (apiBridge?.updateReportedAccount) {
        const body = {
          ...(status ? { status } : {}),
          ...(adminResponse !== undefined ? { admin_response: adminResponse } : {}),
          ...(recipientRole ? { recipient_role: recipientRole } : {}),
          ...(sendNotification ? { send_notification: true } : {}),
        };
        const updated = await apiBridge.updateReportedAccount(reportId, body);
        bus?.upsertReportedAccountFromServer?.(updated);
      } else {
        if (status) bus?.updateReportedAccountStatus?.(reportId, status);
        if (adminResponse) bus?.sendAdminReportResponse?.(reportId, adminResponse);
      }
      root.playConfirm?.();
      notify(sendNotification ? `Notifikasi laporan ${reportId} terkirim ke ${recipientRole === "reported" ? "Reported" : "Reporter"}.` : `Moderasi laporan ${reportId} disimpan (${status || "respons"}).`, "success");
      renderFn?.();
      return { ok: true };
    } catch (err) {
      notify(`Gagal menyimpan moderasi: ${err?.detail || err?.message || "HTTP error"}`, "error");
      renderFn?.();
      return { ok: false, error: err };
    }
  }

  const api = { applyModerationDecision };
  root.ActorBlockDialog = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : window);
