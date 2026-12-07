/** Commensys Admin Web Security Client Facade (Bagian 8). */
(function (root) {
  const parts = root.CommensysSecurityParts || {};
  const store = parts.store || (typeof require === "function" ? require("./security/session_store.js") : null);
  const createAuthClient =
    parts.createAuthClient || (typeof require === "function" ? require("./security/auth_client.js").createAuthClient : null);

  if (!store || !createAuthClient) {
    throw new Error("CommensysSecurity submodules session_store & auth_client must be loaded.");
  }

  const client = createAuthClient(store);
  const securityApi = {
    getApiBase: store.getApiBase,
    computeFingerprint: store.computeFingerprint,
    initCsrf: client.initCsrf,
    secureFetch: client.secureFetch,
    adminLogin: client.adminLogin,
    issueJitToken: client.issueJitToken,
    adminLogout: client.adminLogout,
    getSessionState: client.getSessionState,
    getToken: () => store.session.token || store.loadSession().token || "",
  };

  root.CommensysSecurity = securityApi;
  if (typeof module !== "undefined" && module.exports) {
    module.exports = securityApi;
  }
})(typeof globalThis !== "undefined" ? globalThis : window);
