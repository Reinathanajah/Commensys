/** Multi-tier W3C Browser GPS + Cloud BeaconDB + In-App Presence Device Auto-Locator. */
(function (root) {
  let _locateSeq = 0;

  function _readBrowserW3cPosition(timeoutMs = 4500) {
    const geo = root.navigator?.geolocation;
    if (!geo || typeof geo.getCurrentPosition !== "function") return Promise.resolve(null);
    return new Promise((resolve) => {
      let settled = false;
      const done = (val) => { if (!settled) { settled = true; resolve(val); } };
      const timer = setTimeout(() => done(null), timeoutMs + 200);
      try {
        geo.getCurrentPosition(
          (pos) => {
            clearTimeout(timer);
            const lat = Number(pos?.coords?.latitude), lng = Number(pos?.coords?.longitude);
            const acc = Number(pos?.coords?.accuracy);
            done(Number.isFinite(lat) && Number.isFinite(lng) ? { lat, lng, accuracy_m: Number.isFinite(acc) ? acc : 65 } : null);
          },
          () => { clearTimeout(timer); done(null); },
          { enableHighAccuracy: true, timeout: timeoutMs, maximumAge: 15000 },
        );
      } catch (err) {
        console.debug?.("[CADLocate] W3C geolocation unavailable:", err?.message || err);
        clearTimeout(timer);
        done(null);
      }
    });
  }

  function _isGenericLabel(v) {
    const clean = String(v || "").trim().toLowerCase();
    return !clean || clean === "lokasi perangkat aktif" || clean === "lokasi terdeteksi" || clean === "indonesia";
  }

  function _composeReverseLabel(rev, lat, lng) {
    const formatted = String(rev?.formatted || "").trim();
    if (!_isGenericLabel(formatted)) return formatted;
    const parts = [rev?.village, rev?.suburb, rev?.district, rev?.city, rev?.regency, rev?.province]
      .map((v) => String(v || "").trim())
      .filter(Boolean);
    const dedup = Array.from(new Set(parts));
    if (dedup.length) return dedup.join(", ");
    const display = String(rev?.display_name || "").trim();
    if (!_isGenericLabel(display)) return display;
    return Number.isFinite(Number(lat)) && Number.isFinite(Number(lng))
      ? `${Number(lat).toFixed(4)}, ${Number(lng).toFixed(4)}`
      : "";
  }

  async function _resolveBrowserLabel(lat, lng) {
    const coordFallback = Number.isFinite(Number(lat)) && Number.isFinite(Number(lng))
      ? `${Number(lat).toFixed(4)}, ${Number(lng).toFixed(4)}`
      : "";
    if (typeof root.ApiBridge?.reverseGeocode !== "function") return coordFallback;
    try {
      const rev = await root.ApiBridge.reverseGeocode(lat, lng);
      return _composeReverseLabel(rev, lat, lng) || coordFallback;
    } catch (err) {
      console.debug?.("[CadAutoLocate] reverse geocode skipped", err?.message || err);
      return coordFallback;
    }
  }

  async function locateCurrentDevice() {
    const seq = ++_locateSeq;
    const browserPos = await _readBrowserW3cPosition(4500);
    if (seq !== _locateSeq) return { cancelled: true };

    if (typeof root.ApiBridge?.autoLocateDevice === "function") {
      try {
        const res = await root.ApiBridge.autoLocateDevice(
          browserPos
            ? { browser_lat: browserPos.lat, browser_lng: browserPos.lng, browser_accuracy_m: browserPos.accuracy_m }
            : {},
        );
        if (seq !== _locateSeq) return { cancelled: true };
        if (res?.resolved && Number.isFinite(Number(res.lat)) && Number.isFinite(Number(res.lng))) {
          const lat = Number(res.lat);
          const lng = Number(res.lng);
          const rawLabel = String(res.label || "").trim();
          const finalLabel = _isGenericLabel(rawLabel) ? await _resolveBrowserLabel(lat, lng) : rawLabel;
          return {
            resolved: true,
            lat,
            lng,
            accuracy_m: Number(res.accuracy_m) || null,
            source: String(res.source || "cloud_auto_locate"),
            label: finalLabel || `${lat.toFixed(4)}, ${lng.toFixed(4)}`,
          };
        }
      } catch (err) {
        console.warn?.("[CadAutoLocate] backend auto-locate fallback", err?.message || err);
      }
    }

    if (seq !== _locateSeq) return { cancelled: true };
    if (browserPos) {
      const resolvedLabel = await _resolveBrowserLabel(browserPos.lat, browserPos.lng);
      return {
        resolved: true,
        lat: browserPos.lat,
        lng: browserPos.lng,
        accuracy_m: browserPos.accuracy_m,
        source: "w3c_browser_geolocation",
        label: resolvedLabel,
      };
    }
    return { resolved: false };
  }

  function invalidateSequence() {
    ++_locateSeq;
  }

  root.CadAutoLocate = {
    locateCurrentDevice,
    resolveBrowserLabel: _resolveBrowserLabel,
    isGenericLabel: _isGenericLabel,
    invalidateSequence,
  };
  if (typeof module !== "undefined" && module.exports) module.exports = root.CadAutoLocate;
})(typeof globalThis !== "undefined" ? globalThis : window);
