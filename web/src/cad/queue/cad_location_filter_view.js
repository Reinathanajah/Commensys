/** Seamless Indonesian Administrative Location + Auto-Locate, Radius & Jarak Terluar View. */
(function (root) {
  const RADIUS_OPTIONS = [["2000", "2 km"], ["5000", "5 km"], ["10000", "10 km"], ["15000", "15 km"]];
  const OUTER_DISTANCE_OPTIONS = [["2000", "2 km"], ["5000", "5 km"], ["10000", "10 km"]];

  function _esc(v) {
    return typeof root.escapeHtml === "function"
      ? root.escapeHtml(v)
      : String(v ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;" }[c]));
  }

  function _renderOptions(items, selectedId, placeholder, selectedFallbackName = "") {
    const curId = String(selectedId || "");
    const rows = [`<option value="">${_esc(placeholder)}</option>`];
    let matched = !curId;
    for (const item of Array.isArray(items) ? items : []) {
      const id = String(item?.id || ""), name = String(item?.name || id);
      if (!id) continue;
      if (id === curId) matched = true;
      rows.push(`<option value="${_esc(id)}"${id === curId ? " selected" : ""}>${_esc(name)}</option>`);
    }
    if (!matched && curId) rows.push(`<option value="${_esc(curId)}" selected>${_esc(selectedFallbackName || curId)}</option>`);
    return rows.join("");
  }

  function _renderSelect({ id, label, value, optionsHtml, disabled = false, required = false, fieldCls = "", clearLevel = "" }) {
    const hasValue = !disabled && Boolean(String(value || "").trim());
    const disAttr = disabled ? ' disabled aria-disabled="true"' : "";
    const reqAttr = required ? ' required aria-required="true"' : "";
    const reqDot = required ? ` <span class="cad-loc-required-dot" aria-label="wajib diisi" title="Wajib diisi">*</span>` : "";
    const clrBtn = hasValue && clearLevel
      ? `<button type="button" class="btn-clear-loc-field cad-loc-clear-btn" data-clear-level="${clearLevel}" title="Hapus ${_esc(label)}" aria-label="Hapus ${_esc(label)}">×</button>`
      : "";
    const cls = `cad-loc-select${hasValue ? " has-value" : ""}${disabled ? " is-dimmed" : ""}`;
    return `
      <div class="cad-loc-field${disabled ? " is-dimmed" : ""}${fieldCls ? ` ${fieldCls}` : ""}">
        <div class="flex items-center justify-between gap-1"><label for="${id}" class="cad-loc-label">${_esc(label)}${reqDot}</label>${clrBtn}</div>
        <select id="${id}" class="${cls}" aria-label="${_esc(label)}"${disAttr}${reqAttr}>${optionsHtml}</select>
      </div>
    `;
  }

  function _renderAutoLocateControl(s, rightDisabled) {
    const checked = !rightDisabled && Boolean(s.autoLocateEnabled);
    const locating = checked && Boolean(s.isAutoLocating);
    const cls = `cad-autolocate-btn${checked ? " is-active" : ""}${rightDisabled ? " is-dimmed" : ""}`;
    const checkIcon = checked
      ? `<svg width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="20 6 9 17 4 12"/></svg>`
      : "";
    const tip = checked && s.autoLocateSource ? `Sumber: ${s.autoLocateSource}${s.resolvedLabel ? ` (${s.resolvedLabel})` : ""}` : "Lacak lokasi perangkat otomatis";
    return `
      <div class="cad-loc-field${rightDisabled ? " is-dimmed" : ""}">
        <button id="btn-auto-locate" type="button" role="checkbox" aria-checked="${checked ? "true" : "false"}" aria-busy="${locating ? "true" : "false"}" title="${_esc(tip)}"${rightDisabled ? ' disabled aria-disabled="true"' : ""} class="${cls}">
          <span class="cad-autolocate-box${checked ? " is-checked" : ""}" aria-hidden="true">${checkIcon}</span>
          <span class="cad-loc-label cad-autolocate-label">Auto-Locate</span>
        </button>
      </div>
    `;
  }

  function _renderWilayahColumn(s, autoOn) {
    const emptyIfAuto = (list) => (autoOn ? [] : list);
    const valIfAuto = (val) => (autoOn ? "" : val);
    const kotaPlaceholder = s.provinceId && !autoOn ? "Semua Kota" : "-";
    const specs = [
      { id: "select-filter-kelurahan", label: "Kelurahan", value: s.villageId, list: s.villages, ph: "Semua Kelurahan", fb: s.villageName, clearLevel: "village" },
      { id: "select-filter-kecamatan", label: "Kecamatan", value: s.districtId, list: s.districts, ph: "Semua Kecamatan", fb: s.districtName, clearLevel: "district" },
      { id: "select-filter-kota", label: "Kota", value: s.regencyId, list: s.regencies, ph: kotaPlaceholder, fb: s.regencyName, clearLevel: "regency" },
      { id: "select-filter-provinsi", label: "Provinsi", value: s.provinceId, list: s.provinces, ph: "-", fb: s.provinceName, clearLevel: "province" },
    ];
    return specs
      .map((item) => _renderSelect({
        id: item.id,
        label: item.label,
        value: item.value,
        optionsHtml: _renderOptions(emptyIfAuto(item.list), valIfAuto(item.value), item.ph, item.fb),
        disabled: autoOn,
        clearLevel: item.clearLevel,
      }))
      .join("\n");
  }

  function _collapsedSummaryText(s, autoOn) {
    if (autoOn) {
      const km = Math.round((Number(s.radiusM) || 5000) / 1000);
      return s.resolvedLabel ? `${s.resolvedLabel} · ${km} km` : `Auto-Locate · ${km} km`;
    }
    const parts = [s.villageName, s.districtName, s.regencyName, s.provinceName].filter(Boolean);
    return parts.length ? parts.slice(0, 2).join(", ") : "";
  }

  function renderLocationRadiusPanel(filterState) {
    const s = filterState || (typeof root.cadLocationFilter !== "undefined" ? root.cadLocationFilter : {});
    const leftHasValue = Boolean(s.villageId || s.districtId || s.regencyId || s.provinceId);
    const autoOn = !leftHasValue && Boolean(s.autoLocateEnabled);
    const needsOuter = !autoOn && Boolean(s.districtId || s.villageId);
    const effRadius = autoOn ? (s.radiusM || "5000") : "";
    const toOpt = ([id, name]) => ({ id, name });
    const radiusOpts = _renderOptions(RADIUS_OPTIONS.map(toOpt), effRadius, "Pilih Radius");
    const outerOpts = _renderOptions(OUTER_DISTANCE_OPTIONS.map(toOpt), s.outerDistanceM, "Pilih Jarak");
    const outerSelect = needsOuter
      ? _renderSelect({ id: "select-filter-jarak-terluar", label: "Jarak Terluar", value: s.outerDistanceM, optionsHtml: outerOpts, required: true, fieldCls: "cad-loc-outer-field" })
      : "";
    const collapsed = Boolean(s.collapsed);
    const summaryText = _collapsedSummaryText(s, autoOn);
    const summaryHtml = summaryText ? `<span class="cad-loc-collapsed-summary">${_esc(summaryText)}</span>` : "";

    return `
      <div id="cad-location-filter-shell" class="cad-loc-collapsible-shell" data-collapsed="${collapsed ? "true" : "false"}">
        <div id="cad-location-filter-collapse" class="cad-loc-collapse-body">
          <div class="cad-loc-collapse-inner">
            <div id="cad-location-filter-panel" class="cad-location-filter-panel" role="region" aria-label="Filter Wilayah dan Radius">
              <div class="cad-loc-col-left">
                ${_renderWilayahColumn(s, autoOn)}
                <div class="cad-loc-field">
                  <span class="cad-loc-label">Negara</span>
                  <div id="cad-loc-country-value" class="cad-loc-static-value">Indonesia</div>
                </div>
              </div>
              <div class="cad-loc-col-right">
                ${_renderAutoLocateControl(s, leftHasValue)}
                ${_renderSelect({ id: "select-filter-radius", label: "Radius", value: effRadius, optionsHtml: radiusOpts, disabled: leftHasValue || !autoOn })}
                ${outerSelect}
              </div>
            </div>
          </div>
        </div>
        <button id="btn-toggle-location-filter" type="button" class="cad-loc-collapse-handle" aria-expanded="${collapsed ? "false" : "true"}" aria-controls="cad-location-filter-collapse" title="${collapsed ? "Buka Filter Lokasi" : "Tutup Filter Lokasi"}">
          ${summaryHtml}
          <svg class="cad-loc-collapse-chevron" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.3" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="6 9 12 15 18 9"/></svg>
        </button>
      </div>
    `;
  }

  root.CadLocationFilterView = { renderLocationRadiusPanel, RADIUS_OPTIONS, OUTER_DISTANCE_OPTIONS };
  root.renderLocationRadiusPanel = renderLocationRadiusPanel;
  if (typeof module !== "undefined" && module.exports) module.exports = root.CadLocationFilterView;
})(typeof globalThis !== "undefined" ? globalThis : window);
