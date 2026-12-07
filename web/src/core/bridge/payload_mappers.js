/** Category & Urgency normalization helpers + HTTP Error class for ApiBridge. */
(function (root) {
  class ApiHttpError extends Error {
    constructor(status, detail) {
      super(detail || `HTTP ${status}`);
      this.name = "ApiHttpError";
      this.status = status;
      this.detail = detail || `HTTP ${status}`;
    }
  }

  const CATEGORY_TO_BACKEND = {
    medis: "medical", medical: "medical",
    kebakaran: "fire", fire: "fire",
    kecelakaan: "accident", accident: "accident",
    keamanan: "security", security: "security",
    fasilitas: "facility", facility: "facility",
    lainnya: "other", other: "other", sos: "other",
  };

  const URGENCY_TO_BACKEND = {
    emergency: "P1", p1: "P1",
    urgent: "P2", p2: "P2",
    moderate: "P3", p3: "P3",
    normal: "P4", p4: "P4",
  };

  function toBackendCategory(value) {
    if (!value) return undefined;
    const key = String(value).trim().toLowerCase();
    if (key === "sos") return undefined;
    return CATEGORY_TO_BACKEND[key] || "other";
  }

  function toBackendUrgency(value) {
    if (!value) return undefined;
    return URGENCY_TO_BACKEND[String(value).trim().toLowerCase()] || "P2";
  }

  const STATUS_TO_BACKEND = {
    acknowledged: "acknowledged", broadcast: "broadcast", broadcasting: "broadcast",
    offered: "offered", accepted: "accepted", responded: "accepted",
    resolved: "resolved", closed: "resolved", finished: "resolved", cancelled: "cancelled",
  };
  const toBackendStatus = (v) => STATUS_TO_BACKEND[String(v || "").trim().toLowerCase()] || "broadcast";

  const exportsObj = { ApiHttpError, toBackendCategory, toBackendUrgency, toBackendStatus };
  root.ApiBridgeMappers = exportsObj;
  if (typeof module !== "undefined" && module.exports) module.exports = exportsObj;
})(typeof globalThis !== "undefined" ? globalThis : window);
