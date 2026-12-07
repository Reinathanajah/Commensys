/** Commensys Admin Web Auth Client, CSRF Double-Submit & JIT Token Exchange (Bagian 8). */
(function (root) {
  async function _initCsrf(store) {
    try {
      const res = await fetch(`${store.getApiBase()}/api/auth/csrf`, { method: "GET", credentials: "include" });
      if (!res.ok) return "";
      const data = await res.json();
      store.session = { ...store.session, csrfToken: data.csrfToken || data.csrf_token || store.getCookie("commensys_csrf") };
      store.saveSession(store.session);
      return store.session.csrfToken;
    } catch (err) {
      console.warn?.("[AuthClient] CSRF prefetch failed:", err?.message || err);
      return store.session.csrfToken || "";
    }
  }

  async function _secureFetch(store, route, options = {}) {
    const url = route.startsWith("http") ? route : `${store.getApiBase()}${route}`;
    const headers = { ...(options.headers || {}) };
    headers["X-Client-Fingerprint"] = store.computeFingerprint();
    if (store.session.token && !headers.Authorization) {
      headers.Authorization = `Bearer ${store.session.token}`;
    }
    const method = (options.method || "GET").toUpperCase();
    if (["POST", "PUT", "PATCH", "DELETE"].includes(method)) {
      const csrf = store.session.csrfToken || store.getCookie("commensys_csrf");
      if (csrf && !headers["X-CSRF-Token"]) headers["X-CSRF-Token"] = csrf;
      if (options.body && typeof options.body === "string" && !headers["Content-Type"]) {
        headers["Content-Type"] = "application/json";
      }
    }
    return fetch(url, { ...options, headers, credentials: "include" });
  }

  async function _adminLogin(store, username, password) {
    await _initCsrf(store);
    const res = await _secureFetch(store, "/api/auth/login", {
      method: "POST",
      headers: { "X-Commensys-Web-Session": "1" },
      body: JSON.stringify({ username_or_email: username, password }),
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(data.detail || `Login gagal (${res.status})`);
    if (data?.user?.role !== "admin") {
      throw new Error(`Akun '${username}' ber-role '${data?.user?.role || "?"}', wajib role admin.`);
    }
    store.session = { ...store.session, token: data.access_token, user: data.user };
    store.saveSession(store.session);
    return data;
  }

  function _resolveJitPassword(passwordOverride) {
    const jitInput = typeof document !== "undefined" ? document.getElementById("input-jit-password") : null;
    const fromInput = jitInput?.value || "";
    if (jitInput) jitInput.value = "";
    const prompted = (!passwordOverride && !fromInput && typeof root.prompt === "function")
      ? root.prompt("Masukkan password admin kembali untuk verifikasi JIT:")
      : "";
    return String(passwordOverride || fromInput || prompted || "").trim();
  }

  async function _issueJitToken(store, passwordOverride) {
    const pw = _resolveJitPassword(passwordOverride);
    if (!pw) throw new Error("Masukkan password admin kembali untuk verifikasi JIT.");
    const res = await _secureFetch(store, "/api/auth/jit", { method: "POST", body: JSON.stringify({ password: pw }) });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(data.detail || `Gagal menerbitkan JIT token (${res.status})`);
    store.session = { ...store.session, jitToken: data.jit_token || "" };
    store.saveSession(store.session);
    return data.jit_token;
  }

  function _adminLogout(store) {
    store.session = { token: "", user: null, csrfToken: store.session.csrfToken || "", jitToken: "" };
    store.saveSession(store.session);
  }

  function _getSessionState(store) {
    return {
      authenticated: Boolean(store.session.token && store.session.user?.role === "admin"),
      user: store.session.user,
      hasCsrf: Boolean(store.session.csrfToken || store.getCookie("commensys_csrf")),
      fingerprint: store.computeFingerprint(),
    };
  }

  function createAuthClient(store) {
    return {
      initCsrf: () => _initCsrf(store),
      secureFetch: (route, options) => _secureFetch(store, route, options),
      adminLogin: (username, password) => _adminLogin(store, username, password),
      issueJitToken: (passwordOverride) => _issueJitToken(store, passwordOverride),
      adminLogout: () => _adminLogout(store),
      getSessionState: () => _getSessionState(store),
    };
  }

  root.CommensysSecurityParts = { ...(root.CommensysSecurityParts || {}), createAuthClient };
  if (typeof module !== "undefined" && module.exports) {
    module.exports = { createAuthClient };
  }
})(typeof globalThis !== "undefined" ? globalThis : window);
