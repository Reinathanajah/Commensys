/**
 * Commensys Web XSS, URL, and CSV Injection Sanitization Utilities (Bagian 8).
 * Commensys production XSS & CSV formula protection in plain browser JS.
 */
(function (root) {
  function escapeHtml(value) {
    if (value === null || value === undefined) return "";
    return String(value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;")
      .replace(/`/g, "&#96;");
  }

  function sanitizeUrl(value) {
    const raw = String(value || "").trim();
    if (!raw) return "#";
    if (raw.startsWith("/") && !raw.startsWith("//") && !/["'<>`\\\s]/.test(raw)) {
      return raw;
    }
    if (/^data:(image|audio|video)\/[a-z0-9.+-]+;base64,[A-Za-z0-9+/=\s]+$/i.test(raw)) {
      return raw;
    }
    if (!/^https?:\/\//i.test(raw)) return "#";
    try {
      const parsed = new URL(raw);
      if (parsed.protocol === "http:" || parsed.protocol === "https:") {
        return parsed.href;
      }
    } catch (err) {
      console.debug?.("[Sanitize] Rejected malformed URL:", err?.message || err);
      return "#";
    }
    return "#";
  }

  function sanitizeCsvCell(value) {
    const text = value === null || value === undefined ? "" : String(value);
    const trimmed = text.replace(/\r?\n/g, " ").trim();
    const formulaPrefix = /^[=+\-@\t\r]/;
    const safe = formulaPrefix.test(trimmed) ? `'${trimmed}` : trimmed;
    if (/[",]/.test(safe)) {
      return `"${safe.replace(/"/g, '""')}"`;
    }
    return safe;
  }

  function authorizeMediaUrl(value) {
    const safe = sanitizeUrl(value);
    if (!safe.startsWith("/api/media/") && !safe.includes("/api/media/")) return safe;
    if (/[?&]token=/.test(safe)) return safe;
    try {
      const secToken = root.CommensysSecurity?.getToken?.();
      const raw = root.sessionStorage?.getItem("commensys_admin_sec_v1");
      const token = secToken || (raw ? JSON.parse(raw)?.token : null);
      if (!token) return safe;
      const sep = safe.includes("?") ? "&" : "?";
      return `${safe}${sep}token=${encodeURIComponent(token)}`;
    } catch (err) {
      console.warn?.("[Sanitize] Media token lookup failed:", err?.message || err);
      return safe;
    }
  }

  const api = { escapeHtml, sanitizeUrl, sanitizeCsvCell, authorizeMediaUrl };
  root.CommensysSanitize = api;
  root.escapeHtml = escapeHtml;
  root.sanitizeUrl = sanitizeUrl;
  root.sanitizeCsvCell = sanitizeCsvCell;
  root.authorizeMediaUrl = authorizeMediaUrl;

  if (typeof module !== "undefined" && module.exports) {
    module.exports = api;
  }
})(typeof globalThis !== "undefined" ? globalThis : window);

