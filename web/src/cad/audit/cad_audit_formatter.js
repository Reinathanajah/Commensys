/** Structured & WCAG-Verified Verbal Forensic Log Activity Formatter. */
(function (root) {
  const _LEVEL_SPECS = {
    P1: { label: "Emergency", color: "#B42318" }, EMERGENCY: { label: "Emergency", color: "#B42318" },
    P2: { label: "Urgent", color: "#C2410C" }, URGENT: { label: "Urgent", color: "#C2410C" },
    P3: { label: "Moderate", color: "#A16207" }, MODERATE: { label: "Moderate", color: "#A16207" },
    P4: { label: "Normal", color: "#15803D" }, NORMAL: { label: "Normal", color: "#15803D" },
  };
  const _STATUS_SPECS = {
    cancelled: { label: "Cancelled", color: "#B91C1C" },
    resolved: { label: "Finished", color: "#1D4ED8" }, closed: { label: "Finished", color: "#1D4ED8" }, finished: { label: "Finished", color: "#1D4ED8" },
    offered: { label: "Offered", color: "#047857" },
    accepted: { label: "Accepted", color: "#047857" }, responded: { label: "Accepted", color: "#047857" },
    in_progress: { label: "Accepted", color: "#047857" }, handling: { label: "Accepted", color: "#047857" },
    acknowledged: { label: "Acknowledged", color: "#C2410C" },
    broadcast: { label: "Broadcasting", color: "#C2410C" }, broadcasting: { label: "Broadcasting", color: "#C2410C" },
  };
  const _cleanName = (v) => String(v || "").replace(/\s*\((?:reporter|pelapor|admin|volunteer|relawan)\)\s*/gi, " ").trim();
  const _seg = (text, kind = "plain", color = null) => ({ text: String(text ?? ""), kind, color });
  const _levelSpec = (v) => _LEVEL_SPECS[String(v || "").trim().toUpperCase()] || { label: String(v || "Normal"), color: "#15803D" };
  const _statusSpec = (v) => _STATUS_SPECS[String(v || "").trim().toLowerCase()] || { label: String(v || "Broadcasting"), color: "#C2410C" };

  const _statusChangeSegs = (ev, statusVal, rep) => {
    const ss = _statusSpec(statusVal);
    return [_seg("Mengubah status Event "), _seg(ev, "bold_black"), _seg(" menjadi "), _seg(ss.label, "colored_bold", ss.color), _seg(" oleh "), _seg(rep, "bold_red")];
  };
  const _deleteEventSegs = (ev, rep) => [_seg("Menghapus Event "), _seg(ev, "bold_black"), _seg(" oleh "), _seg(rep, "bold_red")];
  const _correctTriageSegs = ({ d, ev }) => {
    const urg = d.urgency || d.after?.urgency || d.after?.ai_suggested_urgency;
    if (urg) {
      const ls = _levelSpec(urg);
      return [_seg("Mengubah triase Event "), _seg(ev, "bold_black"), _seg(" menjadi "), _seg(ls.label, "colored_bold", ls.color)];
    }
    return [_seg("Mengubah triase Event "), _seg(ev, "bold_black"), _seg(" menjadi "), _seg(d.category || d.ai_category || "Diperbarui", "bold_black")];
  };
  const _contactUnmaskSegs = ({ d, ev, targetName }) =>
    String(d.intent || "").toLowerCase() === "call"
      ? [_seg("Melakukan Call terhadap user "), _seg(targetName, "bold_red")]
      : [_seg("Mengakses kontak pelapor Event "), _seg(ev, "bold_black"), _seg(" oleh "), _seg(targetName, "bold_red")];
  const _userDeletedSegs = ({ d, incId, ev, rep, targetName, targetEmail }) =>
    incId && incId !== "SYSTEM-ADMIN" && d.event_title
      ? _deleteEventSegs(ev, rep)
      : [_seg("Menghapus akun user "), _seg(targetName, "bold_red"), _seg(" dengan "), _seg("email", "italic"), _seg(" "), _seg(targetEmail, "bold_black")];
  const _userCreatedSegs = ({ d, targetName, targetEmail }) =>
    d.email || d.target_email
      ? [_seg("Membuat akun user "), _seg(targetName, "bold_red"), _seg(" dengan "), _seg("email", "italic"), _seg(" "), _seg(targetEmail, "bold_black")]
      : [_seg("Membuat akun user "), _seg(targetName, "bold_red")];
  const _createEventSegs = ({ d, ev, rep }) => {
    if (Array.isArray(d.seeded_ids)) return [_seg("Membuat Event awal sistem ("), _seg(String(d.seeded_ids.length), "bold_black"), _seg(" tiket)")];
    const ch = d.quick_sos || String(d.channel || "").toLowerCase() === "sos" ? "SOS" : "Laporan";
    return [_seg("Membuat Event "), _seg(ev, "bold_black"), _seg(` melalui kanal ${ch} oleh `), _seg(rep, "bold_red")];
  };
  const _aiTriageSegs = ({ d, ev }) => {
    const ls = _levelSpec(d.urgency || d.ai_suggested_urgency || d.after?.ai_suggested_urgency || d.after?.urgency || "P3");
    return [_seg("Laya menganalisis triase Event "), _seg(ev, "bold_black"), _seg(" menjadi "), _seg(ls.label, "colored_bold", ls.color)];
  };
  const _reportedNotifySegs = ({ d, incId }) => {
    const who = String(d.recipient_role || "").toLowerCase() === "reported" ? "Reported" : "Reporter";
    const rname = _cleanName(d.recipient_display_name || d.target_display_name);
    return [_seg("Mengirim notifikasi laporan "), _seg(incId || "-", "bold_black"), _seg(` ke ${who}`), ...(rname ? [_seg(" "), _seg(rname, "bold_red")] : [])];
  };

  const _ACTION_HANDLERS = {
    ADMIN_PURGE: ({ ev, rep }) => _deleteEventSegs(ev, rep),
    CORRECT: _correctTriageSegs,
    TRIASE_MANUAL: _correctTriageSegs,
    KOREKSI_TRIASE_MANUAL: _correctTriageSegs,
    STATUS_ADJUST: ({ d, ev, rep }) => _statusChangeSegs(ev, d.status, rep),
    STATUS_MANUAL: ({ d, ev, rep }) => _statusChangeSegs(ev, d.status, rep),
    ADMIN_CALL_USER: ({ targetName }) => [_seg("Melakukan Call terhadap user "), _seg(targetName, "bold_red")],
    ADMIN_DIRECT_MESSAGE: ({ targetName }) => [_seg("Mengirim Direct Message ke user "), _seg(targetName, "bold_red")],
    ADMIN_BROADCAST_MESSAGE: ({ d }) => [
      _seg("Mengirim Broadcast Message ke "),
      _seg(String(d.location_label || "seluruh pengguna online"), "bold_black"),
      _seg(` (${Number(d.recipient_count ?? 0)} pengguna)`),
    ],
    CONTACT_UNMASK: _contactUnmaskSegs,
    AKSES_KONTAK: _contactUnmaskSegs,
    MANAGED_USER_DELETED: _userDeletedSegs,
    ADMIN_ACCOUNT_DELETED: _userDeletedSegs,
    MANAGED_USER_CREATED: _userCreatedSegs,
    ADMIN_ACCOUNT_CREATED: _userCreatedSegs,
    MANAGED_USER_UPDATED: ({ targetName }) => [_seg("Memperbarui akun user "), _seg(targetName, "bold_red")],
    RESOLVE: ({ ev, rep }) => _statusChangeSegs(ev, "resolved", rep),
    PENUGASAN_SELESAI: ({ ev, rep }) => _statusChangeSegs(ev, "resolved", rep),
    CANCEL: ({ ev, rep }) => _statusChangeSegs(ev, "cancelled", rep),
    CREATE: _createEventSegs,
    SOS_DIAJUKAN: _createEventSegs,
    LAPORAN_TERDAFTAR: _createEventSegs,
    BROADCAST: ({ ev, rep }) => [_seg("Menyiarkan Event "), _seg(ev, "bold_black"), _seg(" ke relawan oleh "), _seg(rep, "bold_red")],
    SIARAN_DISPATCH: ({ ev, rep }) => [_seg("Menyiarkan Event "), _seg(ev, "bold_black"), _seg(" ke relawan oleh "), _seg(rep, "bold_red")],
    AI_CLASSIFY: _aiTriageSegs,
    AI_TRIAGE: _aiTriageSegs,
    ASSIGNMENT_OFFER: ({ ev, vol }) => [_seg("Menawarkan penugasan Event "), _seg(ev, "bold_black"), _seg(" kepada relawan "), _seg(vol, "bold_red")],
    ASSIGNMENT_ACCEPT: ({ ev, vol }) => [_seg("Relawan "), _seg(vol, "bold_red"), _seg(" menerima penugasan Event "), _seg(ev, "bold_black")],
    ASSIGNMENT_REJECT: ({ ev, vol }) => [_seg("Relawan "), _seg(vol, "bold_red"), _seg(" menolak penugasan Event "), _seg(ev, "bold_black")],
    ASSIGNMENT_ABANDON: ({ ev, vol }) => [_seg("Relawan "), _seg(vol, "bold_red"), _seg(" melepas penugasan Event "), _seg(ev, "bold_black")],
    CLUSTER_RECOMPUTE: ({ d }) => [_seg("Memperbarui klaster DBSCAN sebanyak "), _seg(String(d.updated_count ?? 0), "bold_black"), _seg(" event")],
    CLUSTER_LINK: ({ d, ev }) => [_seg("Menggabungkan Event "), _seg(ev, "bold_black"), _seg(" ke klaster DBSCAN "), _seg(String(d.cluster_id || "-"), "bold_black")],
    KLASTER_DBSCAN: ({ d, ev }) => [_seg("Menggabungkan Event "), _seg(ev, "bold_black"), _seg(" ke klaster DBSCAN "), _seg(String(d.cluster_id || "-"), "bold_black")],
    DEDUPLICATE: ({ d, ev }) => [_seg("Mendeduplikasi "), _seg(String((d.deduplicated_ids || []).length || 1), "bold_black"), _seg(" event ke Event "), _seg(ev, "bold_black")],
    DEDUPLIKASI_KLASTER: ({ d, ev }) => [_seg("Mendeduplikasi "), _seg(String((d.deduplicated_ids || []).length || 1), "bold_black"), _seg(" event ke Event "), _seg(ev, "bold_black")],
    SPLIT: ({ ev }) => [_seg("Memisahkan Event "), _seg(ev, "bold_black"), _seg(" dari klaster DBSCAN")],
    PISAHKAN_KLASTER: ({ ev }) => [_seg("Memisahkan Event "), _seg(ev, "bold_black"), _seg(" dari klaster DBSCAN")],
    REPORTED_ACCOUNT_CREATE: ({ d, targetName }) => [_seg("Melaporkan akun "), _seg(d.target || targetName, "bold_red")],
    LAPOR_AKUN: ({ d, targetName }) => [_seg("Melaporkan akun "), _seg(d.target || targetName, "bold_red")],
    REPORTED_ACCOUNT_NOTIFY: _reportedNotifySegs,
    REPORTED_ACCOUNT_ARCHIVE: ({ incId }) => [_seg("Mengarsipkan tampilan kartu laporan "), _seg(incId || "-", "bold_black")],
    REPORTED_ACCOUNT_UPDATE: ({ incId }) => [_seg("Memperbarui laporan akun "), _seg(incId || "-", "bold_black")],
    STATUS_AKUN: ({ incId }) => [_seg("Memperbarui laporan akun "), _seg(incId || "-", "bold_black")],
    RESPON_AKUN: ({ incId }) => [_seg("Memperbarui laporan akun "), _seg(incId || "-", "bold_black")],
    ADMIN_DEVICE_REGISTERED: ({ d, entry }) => [_seg("Mendaftarkan perangkat Admin "), _seg(String(d.device_id || entry.device_id || "-"), "bold_black")],
    JIT_ELEVATE: () => [_seg("Mengaktivasi otorisasi JIT sesi Admin")],
    AUDIT_EXPORT: ({ d }) => [_seg("Mengekspor Log Activity dalam format "), _seg(String(d.format || "json").toUpperCase(), "bold_black")],
    AUTH_LOGIN: ({ d }) => [_seg("Login Admin oleh "), _seg(_cleanName(d.display_name || d.username || "Admin"), "bold_red")],
    AUTH_LOGIN_OTP_REQUESTED: ({ d }) => [_seg("Login Admin oleh "), _seg(_cleanName(d.display_name || d.username || "Admin"), "bold_red")],
    AUTH_LOGIN_FAILED: ({ d }) => [_seg("Percobaan login gagal untuk identitas "), _seg(String(d.username || d.identifier || "-"), "bold_black")],
  };

  function _firstNonEmpty(values, fallback) {
    for (const v of values) {
      if (v) return v;
    }
    return fallback;
  }

  function _extractAuditCtx(log) {
    const entry = log || {};
    const d = entry.detail && typeof entry.detail === "object" ? entry.detail : {};
    const incId = String(entry.incident_id || entry.ticket_id || "").trim();
    const fallbackEv = incId && incId !== "SYSTEM-ADMIN" ? incId : "";
    return {
      entry,
      d,
      act: String(entry.action || "").trim().toUpperCase(),
      incId,
      ev: String(_firstNonEmpty([d.event_title, entry.event_title, d.title, fallbackEv], "Event")).trim(),
      rep: _cleanName(_firstNonEmpty([d.reporter_name, entry.reporter_name, d.reporter], "")) || "Anonim",
      targetName: _cleanName(_firstNonEmpty([d.target_display_name, d.display_name, d.reporter_name, d.target, d.username, d.target_id], "")) || "User",
      targetEmail: String(_firstNonEmpty([d.target_email, d.email, d.target_id], "-")).trim(),
      vol: _cleanName(d.volunteer_name || d.volunteer_ref) || "Relawan",
    };
  }

  function _formatFallbackSegments(entry, d, ev) {
    if (entry.details) return [_seg(String(entry.details).trim())];
    const kvs = Object.entries(d).filter(([k, v]) => !k.startsWith("_") && v != null && typeof v !== "object").map(([k, v]) => `${k}: ${v}`);
    return [_seg(kvs.length ? kvs.join(", ") : `Aktivitas sistem pada Event ${ev}`)];
  }

  function buildAuditSegments(log) {
    const ctx = _extractAuditCtx(log);
    const handler = _ACTION_HANDLERS[ctx.act];
    return handler ? handler(ctx) : _formatFallbackSegments(ctx.entry, ctx.d, ctx.ev);
  }

  function formatAuditDetails(log) {
    return buildAuditSegments(log).map((s) => s.text).join("");
  }

  function formatAuditDetailsHtml(log, escFn) {
    const esc = typeof escFn === "function" ? escFn : (v) => String(v ?? "");
    return buildAuditSegments(log).map((s) => {
      const safe = esc(s.text);
      if (s.kind === "bold_black") return `<strong style="font-weight:700;color:#111827">${safe}</strong>`;
      if (s.kind === "bold_red") return `<strong style="font-weight:700;color:#DC2626">${safe}</strong>`;
      if (s.kind === "colored_bold") return `<strong style="font-weight:700;color:${esc(s.color || "#111827")}">${safe}</strong>`;
      if (s.kind === "italic") return `<em style="font-style:italic">${safe}</em>`;
      return safe;
    }).join("");
  }

  const exported = { formatAuditDetails, formatAuditDetailsHtml, buildAuditSegments };
  root.CadAuditFormatter = exported;
  Object.assign(root, exported);
  if (typeof module !== "undefined" && module.exports) module.exports = exported;
})(typeof globalThis !== "undefined" ? globalThis : window);
