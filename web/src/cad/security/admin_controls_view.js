/** Remote Control Toggles (Freeze/Laya/DBSCAN) & Multi-Admin Roster UI (Bagian 8). */
(function (root) {
  const esc = (v) => (typeof root.escapeHtml === "function" ? root.escapeHtml(v) : String(v ?? ""));

  function renderRemoteControlsAndRoster(state, policy) {
    const frozen = Boolean(policy?.remote_freeze);
    const layaOn = policy?.laya_enabled !== false;
    const dbscanOn = policy?.dbscan_auto_link !== false;
    const roster = Array.isArray(state.adminRoster) ? state.adminRoster : [];
    const rosterHtml = roster.length
      ? roster.map((adm) => {
          const canDel = roster.length > 1;
          return `<span class="inline-flex items-center gap-1 px-2 py-0.5 rounded bg-slate-800 border border-slate-600 text-[10px] font-mono text-slate-200">${esc(adm.display_name || adm.id)}${canDel ? `<button type="button" class="btn-remove-admin text-red-400 hover:text-red-300 font-bold cursor-pointer" data-admin-id="${esc(adm.id)}" title="Hapus Admin">&times;</button>` : ""}</span>`;
        }).join(" ")
      : `<span class="text-[10px] font-mono text-slate-400">Roster admin belum dimuat</span>`;

    return `
      <div class="flex flex-wrap items-center justify-between gap-2 bg-slate-900/90 border border-slate-700/80 rounded px-2.5 py-1.5 text-[11px]">
        <div class="flex flex-wrap items-center gap-1.5">
          <button id="btn-toggle-freeze" type="button" class="px-2 py-0.5 rounded ${frozen ? "bg-red-700 animate-pulse" : "bg-slate-800 border border-slate-600"} text-white font-semibold cursor-pointer">${frozen ? "BEKU (Aktif)" : "Freeze Operasi"}</button>
          <button id="btn-toggle-laya" type="button" class="px-2 py-0.5 rounded ${layaOn ? "bg-emerald-800" : "bg-slate-700"} text-white font-semibold cursor-pointer">Laya AI: ${layaOn ? "ON" : "OFF"}</button>
          <button id="btn-toggle-dbscan" type="button" class="px-2 py-0.5 rounded ${dbscanOn ? "bg-sky-800" : "bg-slate-700"} text-white font-semibold cursor-pointer">DBSCAN Link: ${dbscanOn ? "ON" : "OFF"}</button>
          <label for="input-jit-password" class="sr-only">Password Konfirmasi JIT</label>
          <input id="input-jit-password" type="password" placeholder="JIT pw (opsional)" autocomplete="off" class="bg-slate-950 border border-slate-700 rounded px-2 py-0.5 text-slate-100 w-28 text-[10px]" />
        </div>
        <div class="flex flex-wrap items-center gap-1.5">
          <span class="text-[10px] text-slate-400 font-bold">Multi-Admin (${roster.length}):</span>
          ${rosterHtml}
          <input id="input-new-admin-name" type="text" placeholder="Nama Admin" class="bg-slate-950 border border-slate-700 rounded px-1.5 py-0.5 text-slate-100 w-24 text-[10px]" />
          <input id="input-new-admin-pw" type="password" placeholder="Pass" class="bg-slate-950 border border-slate-700 rounded px-1.5 py-0.5 text-slate-100 w-20 text-[10px]" />
          <button id="btn-add-admin" type="button" class="px-2 py-0.5 rounded bg-sky-700 hover:bg-sky-600 text-white font-semibold cursor-pointer text-[10px]">+ Admin</button>
        </div>
      </div>`;
  }

  async function _runJitPolicyAction(state, monitor, route, bodyObj) {
    state.lastError = "";
    try {
      const sec = root.CommensysSecurity;
      const jit = await sec.issueJitToken();
      const res = await sec.secureFetch(route, {
        method: "POST",
        headers: { "X-JIT-Token": jit },
        body: JSON.stringify(bodyObj),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(data.detail || `HTTP ${res.status}`);
      root.showToast?.("Kebijakan admin diperbarui.", "success");
      await monitor.refreshTopologyAndStatus(state);
    } catch (err) {
      state.lastError = err.message;
      root.__commencysRenderAdmin?.();
    }
  }

  function _bindPolicyToggleButtons(state, monitor) {
    const freezeBtn = document.getElementById("btn-toggle-freeze");
    if (freezeBtn) {
      freezeBtn.onclick = () => {
        const frozen = Boolean(state.graph?.flows?.policy?.remote_freeze ?? state.securityStatus?.remote_freeze);
        return _runJitPolicyAction(state, monitor, "/api/admin/remote/control", { command: frozen ? "unfreeze" : "freeze" });
      };
    }
    const layaBtn = document.getElementById("btn-toggle-laya");
    if (layaBtn) {
      layaBtn.onclick = () => {
        const cur = state.graph?.flows?.policy?.laya_enabled !== false;
        return _runJitPolicyAction(state, monitor, "/api/admin/graph/flows", { laya_enabled: !cur });
      };
    }
    const dbscanBtn = document.getElementById("btn-toggle-dbscan");
    if (dbscanBtn) {
      dbscanBtn.onclick = () => {
        const cur = state.graph?.flows?.policy?.dbscan_auto_link !== false;
        return _runJitPolicyAction(state, monitor, "/api/admin/graph/flows", { dbscan_auto_link: !cur });
      };
    }
  }

  async function _handleAddAdmin(state, monitor) {
    const display_name = document.getElementById("input-new-admin-name")?.value?.trim() || "";
    const password = document.getElementById("input-new-admin-pw")?.value || "";
    state.lastError = "";
    try {
      const res = await root.CommensysSecurity.secureFetch("/api/admin/admins", {
        method: "POST",
        body: JSON.stringify({ display_name, password }),
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(data.detail || `HTTP ${res.status}`);
      root.showToast?.(`Admin '${data.admin?.display_name || display_name}' ditambahkan.`, "success");
      await monitor.refreshTopologyAndStatus(state);
    } catch (err) {
      state.lastError = err.message;
      root.__commencysRenderAdmin?.();
    }
  }

  function _bindAdminRosterActions(state, monitor) {
    const addBtn = document.getElementById("btn-add-admin");
    if (addBtn) addBtn.onclick = () => _handleAddAdmin(state, monitor);
    for (const btn of document.querySelectorAll(".btn-remove-admin")) {
      btn.onclick = async () => {
        const id = btn.getAttribute("data-admin-id");
        if (!id) return;
        const res = await root.CommensysSecurity.secureFetch(`/api/admin/admins/${encodeURIComponent(id)}`, { method: "DELETE" });
        if (!res.ok) {
          state.lastError = (await res.json().catch(() => ({}))).detail || `HTTP ${res.status}`;
        }
        await monitor.refreshTopologyAndStatus(state);
      };
    }
  }

  function bindRemoteControlsAndRoster(state, monitor) {
    if (typeof document === "undefined") return;
    _bindPolicyToggleButtons(state, monitor);
    _bindAdminRosterActions(state, monitor);
  }

  const controlsView = { renderRemoteControlsAndRoster, bindRemoteControlsAndRoster };
  root.CommensysTopologyParts = { ...(root.CommensysTopologyParts || {}), controlsView };
  if (typeof module !== "undefined" && module.exports) module.exports = controlsView;
})(typeof globalThis !== "undefined" ? globalThis : window);
