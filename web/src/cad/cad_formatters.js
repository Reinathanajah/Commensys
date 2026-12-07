/** CAD Command Center Formatting & Badge Helpers */
const _URGENCY_SPECS = {
  P1: { color: "#b42318", label: "Emergency", code: "P1" },
  EMERGENCY: { color: "#b42318", label: "Emergency", code: "P1" },
  P2: { color: "#ea580c", label: "Urgent", code: "P2" },
  URGENT: { color: "#ea580c", label: "Urgent", code: "P2" },
  P3: { color: "#ca8a04", label: "Moderate", code: "P3" },
  MODERATE: { color: "#ca8a04", label: "Moderate", code: "P3" },
  P4: { color: "#16a34a", label: "Normal", code: "P4" },
  NORMAL: { color: "#16a34a", label: "Normal", code: "P4" },
};
const _RESPONDED_STATUSES = new Set(["acknowledged", "responded", "accepted", "in_progress", "handling"]);
const _CAD_MONTHS_ID = ["Januari", "Februari", "Maret", "April", "Mei", "Juni", "Juli", "Agustus", "September", "Oktober", "November", "Desember"];

function formatShortName(fullName) {
  if (!fullName) return "Budi S.";
  const parts = fullName.trim().split(/\s+/);
  return parts.length === 1 ? parts[0] : `${parts[0]} ${parts[1][0].toUpperCase()}.`;
}

const formatTicketId = (id) => (id ? String(id).replace(/-/g, "") : "");
const _urgencySpec = (urgency) => _URGENCY_SPECS[String(urgency || "").toUpperCase()] || _URGENCY_SPECS.P4;
const getPriorityCircleColor = (urgency) => _urgencySpec(urgency).color;
const getLevelLabel = (urgency) => _urgencySpec(urgency).label;
function isLevelMatching(urgency, filter) {
  if (filter === "all") return true;
  const normFilter = String(filter || "").toUpperCase();
  return _URGENCY_SPECS[normFilter] ? _urgencySpec(urgency).code === _urgencySpec(normFilter).code : String(urgency || "").toUpperCase() === normFilter;
}

function formatReporterNameWithoutRole(name) {
  if (!name) return "Pelapor";
  const clean = String(name).replace(/\s*\([^)]*\)/g, "").replace(/\s*\.\s*(reporter|pelapor|admin|volunteer|relawan)\b/gi, "").split("·")[0].trim();
  return clean || "Pelapor";
}

function getReporterAvatarFallbackSvg(name) {
  const clean = formatReporterNameWithoutRole(name);
  const words = clean.split(/\s+/).filter(Boolean);
  const initials = words.length >= 2 ? (words[0][0] + words[1][0]).toUpperCase() : clean.slice(0, 2).toUpperCase() || "PL";
  return `data:image/svg+xml;utf8,<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32"><rect width="32" height="32" fill="%23e2e8f0"/><text x="50%" y="54%" font-family="sans-serif" font-size="12" font-weight="700" fill="%230f172a" text-anchor="middle" dominant-baseline="middle">${initials}</text></svg>`;
}

function getGpsAccuracyTooltipStyle(accuracy) {
  const acc = Number(accuracy) || 12;
  const color = acc > 50 ? "#b42318" : acc > 25 ? "#c2410c" : "#15803d";
  return `color: ${color}; font-weight: 700; font-family: 'JetBrains Mono', monospace; font-variant-numeric: tabular-nums;`;
}

const getReporterPhoto = (inc) => (inc && inc.reporterAvatar) || getReporterAvatarFallbackSvg((inc && (inc.reporterName || inc.id)) || "Pelapor");
const mapLevelToUrgencyCode = (level) => ({ Emergency: "P1", Urgent: "P2", Moderate: "P3", Normal: "P4" }[level] || "P2");
const mapStatusLabelToCode = (label) => ({
  acknowledged: "acknowledged", Acknowledged: "acknowledged",
  broadcast: "broadcast", Broadcast: "broadcast", Broadcasting: "broadcast",
  offered: "offered", Offered: "offered",
  accepted: "accepted", Accepted: "accepted", Responded: "accepted",
  resolved: "resolved", Resolved: "resolved", Closed: "resolved", Finished: "resolved",
  cancelled: "cancelled", Cancelled: "cancelled",
}[String(label || "").trim()] || "broadcast");

function formatStatusMeta(status) {
  const norm = (status || "").toLowerCase();
  if (norm === "cancelled") return { label: "Cancelled", class: "text-red-700 font-semibold" };
  if (norm === "resolved" || norm === "closed") return { label: "Finished", class: "text-blue-700 font-semibold" };
  if (norm === "offered") return { label: "Offered", class: "text-emerald-700 font-semibold" };
  if (_RESPONDED_STATUSES.has(norm) && norm !== "acknowledged") return { label: "Accepted", class: "text-emerald-700 font-semibold" };
  if (norm === "acknowledged") return { label: "Acknowledged", class: "text-orange-700 font-semibold" };
  return { label: "Broadcasting", class: "text-orange-700 font-semibold" };
}

function _parseCadIsoMs(raw) {
  if (!raw || typeof raw !== "string") return NaN;
  const trimmed = raw.trim();
  if (!trimmed) return NaN;
  const iso = /^\d{4}-\d{2}-\d{2} /.test(trimmed) ? trimmed.replace(" ", "T") : trimmed;
  return Date.parse(!/(?:Z|[+-]\d{2}:?\d{2})$/i.test(iso) && /^\d{4}-\d{2}-\d{2}T/.test(iso) ? `${iso}Z` : iso);
}

function formatCategoryLabel(category) {
  const clean = String(category || "").trim().replace(/[_-]+/g, " ");
  if (!clean) return "Other";
  if (clean.toUpperCase() === "SOS") return "SOS";
  return clean.split(/\s+/).map((w) => w.charAt(0).toUpperCase() + w.slice(1).toLowerCase()).join(" ");
}

function formatSubmissionDateTime(inc) {
  if (inc && inc.submissionDisplay) return String(inc.submissionDisplay);
  const st = (inc && inc.stageTimestamps) || {};
  const ms = _parseCadIsoMs((inc && (inc.createdAt || inc.created_at)) || st.acknowledged);
  if (!Number.isFinite(ms)) return String((inc && inc.timestamp) || "-").split("·")[0].trim() || "-";
  const d = new Date(ms + (Number.isFinite(Number(inc && inc.tzOffsetMinutes)) ? Number(inc.tzOffsetMinutes) : 420) * 60000);
  return `${d.getUTCDate()} ${_CAD_MONTHS_ID[d.getUTCMonth()]} ${d.getUTCFullYear()}, ${String(d.getUTCHours()).padStart(2, "0")}:${String(d.getUTCMinutes()).padStart(2, "0")}`;
}

function resolveAirtimeRange(inc) {
  const st = (inc && inc.stageTimestamps) || {};
  const startIso = String(st.broadcast || (inc && (inc.broadcastAt || inc.createdAt)) || st.acknowledged || "");
  const norm = String((inc && inc.status) || "").toLowerCase();
  const isTerminal = norm === "resolved" || norm === "closed" || norm === "cancelled";
  return { startIso, endIso: isTerminal ? String((inc && (inc.resolvedAt || inc.cancelledAt)) || st.resolved || st.cancelled || st.closed || "") : "" };
}

function formatAirtimeDuration(startIso, nowMs = Date.now(), endIso = "") {
  const startMs = _parseCadIsoMs(startIso);
  if (!Number.isFinite(startMs)) return "--";
  const parsedEnd = endIso ? _parseCadIsoMs(endIso) : Number(nowMs);
  const totalSec = Math.max(0, Math.floor(((Number.isFinite(parsedEnd) ? parsedEnd : Date.now()) - startMs) / 1000));
  const days = Math.floor(totalSec / 86400);
  const hrs = Math.floor((totalSec % 86400) / 3600);
  const mins = Math.floor((totalSec % 3600) / 60);
  const secs = totalSec % 60;
  return [days, hrs, mins, secs].map((n) => String(n).padStart(2, "0")).join(":");
}

function sanitizeDialablePhone(raw) {
  if (raw === null || raw === undefined) return null;
  const trimmed = String(raw).trim();
  if (!trimmed || trimmed === "-" || /x|•|\*/i.test(trimmed) || /[^0-9+\-\s()]/.test(trimmed)) return null;
  const compact = trimmed.replace(/[\s\-()]/g, "");
  return /^\+?[0-9]{5,18}$/.test(compact) ? compact : null;
}

function formatMaskedReporterPhone(raw) {
  if (!raw) return "-";
  const trimmed = String(raw).trim();
  if (!trimmed || trimmed === "-") return "-";
  if (/^\+?[\d ]+•{4,}$/.test(trimmed)) return trimmed;
  const clean = sanitizeDialablePhone(trimmed);
  if (!clean) return "-";
  const intl = clean.startsWith("0") ? `+62${clean.slice(1)}` : (clean.startsWith("62") ? `+${clean}` : clean);
  if (intl.startsWith("+62") && intl.length >= 6) {
    const after = intl.slice(3);
    return `+62 ${after.slice(0, 3)}${"•".repeat(Math.max(4, after.length - 3))}`;
  }
  const digits = intl.replace(/^\+/, "");
  return `${intl.startsWith("+") ? "+" : ""}${digits.slice(0, 4)}${"•".repeat(Math.max(4, Math.max(0, digits.length - 4)))}`;
}

if (typeof window !== "undefined") {
  Object.assign(window, {
    formatShortName, formatTicketId, getPriorityCircleColor, getReporterAvatarFallbackSvg,
    formatReporterNameWithoutRole, getGpsAccuracyTooltipStyle, getReporterPhoto, getLevelLabel,
    isLevelMatching, mapLevelToUrgencyCode, mapStatusLabelToCode, formatStatusMeta,
    formatCategoryLabel, formatSubmissionDateTime, resolveAirtimeRange, formatAirtimeDuration,
    sanitizeDialablePhone, formatMaskedReporterPhone,
  });
}
