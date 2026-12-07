/** Commensys Admin Web Session Store & Deterministic Client Fingerprint (Bagian 8). */
(function (root) {
  const STORAGE_KEY = "commensys_admin_sec_v1";

  function getApiBase() {
    if (typeof root.API_BASE_URL === "string" && root.API_BASE_URL) {
      return root.API_BASE_URL.replace(/\/$/, "");
    }
    if (typeof root.COMMENCYS_API_BASE === "string" && root.COMMENCYS_API_BASE) {
      return root.COMMENCYS_API_BASE.replace(/\/$/, "");
    }
    if (typeof window !== "undefined" && window.location && window.location.origin && window.location.origin !== "null") {
      return window.location.origin.replace(/\/$/, "");
    }
    return "http://127.0.0.1:8000";
  }

  function computeFingerprint() {
    try {
      const existing = root.sessionStorage?.getItem("commensys_fp");
      if (existing) return existing;
      const seed = [
        typeof navigator !== "undefined" ? navigator.userAgent : "node",
        typeof screen !== "undefined" ? `${screen.width}x${screen.height}` : "0x0",
        Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC",
      ].join("|");
      let hash = 2166136261;
      for (let i = 0; i < seed.length; i += 1) {
        hash ^= seed.charCodeAt(i);
        hash = Math.imul(hash, 16777619);
      }
      const fp = `web-${(hash >>> 0).toString(16)}`;
      root.sessionStorage?.setItem("commensys_fp", fp);
      return fp;
    } catch (err) {
      console.debug?.("[AdminSession] Fingerprint fallback:", err?.message || err);
      return "web-local";
    }
  }

  function loadSession() {
    try {
      const raw = root.sessionStorage?.getItem(STORAGE_KEY);
      if (!raw) return { token: "", user: null, csrfToken: "", jitToken: "" };
      const parsed = JSON.parse(raw);
      return {
        token: parsed.token || "",
        user: parsed.user || null,
        csrfToken: parsed.csrfToken || "",
        jitToken: parsed.jitToken || "",
      };
    } catch (err) {
      console.warn?.("[AdminSession] sessionStorage read failed:", err?.message || err);
      return { token: "", user: null, csrfToken: "", jitToken: "" };
    }
  }

  function saveSession(next) {
    try {
      root.sessionStorage?.setItem(STORAGE_KEY, JSON.stringify(next));
    } catch (err) {
      console.warn?.("[AdminSession] sessionStorage write failed", err?.message || err);
    }
  }

  function getCookie(name) {
    if (typeof document === "undefined" || !document.cookie) return "";
    for (const part of document.cookie.split(";")) {
      const [k, ...rest] = part.trim().split("=");
      if (k === name) return decodeURIComponent(rest.join("="));
    }
    return "";
  }

  const store = { session: loadSession(), getApiBase, computeFingerprint, loadSession, saveSession, getCookie };
  root.CommensysSecurityParts = { ...(root.CommensysSecurityParts || {}), store };
  if (typeof module !== "undefined" && module.exports) {
    module.exports = store;
  }
})(typeof globalThis !== "undefined" ? globalThis : window);
