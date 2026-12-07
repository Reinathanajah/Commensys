import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import test from "node:test";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..", "..", "..");

function loadScript(relPath, sandbox) {
  const full = path.join(ROOT, relPath);
  const src = fs.readFileSync(full, "utf8");
  vm.runInContext(src, sandbox, { filename: full });
  return src;
}

test("CAD Leaflet Routing: parallel 3-mode prefetch, 0ms switch, TomTom label, and <= 350 LOC", async () => {
  const hudEl = { id: "cad-route-hud-root", innerHTML: "", querySelectorAll: () => [], querySelector: () => null };
  const fetchCalls = [];
  const drawnPolylines = [];
  const drawnMarkers = [];
  const mapHandlers = {};
  const mappersMock = { ApiHttpError: Error, toBackendCategory: (x) => x, toBackendUrgency: (x) => x };
  const sandbox = vm.createContext({
    ApiBridgeMappers: mappersMock,
    window: {
      location: { origin: "http://127.0.0.1:8000" },
      history: { replaceState() {} },
      ApiBridgeMappers: mappersMock,
    },
    document: { getElementById: (id) => (id === "cad-route-hud-root" ? hudEl : null) },
    escapeHtml: (s) => String(s),
    fetch: async (url) => {
      fetchCalls.push(url);
      const profile = new URLSearchParams(url.split("?")[1] || "").get("profile") || "driving";
      const ptsByMode = {
        driving: [[-6.36, 106.82], [-6.355, 106.828], [-6.35, 106.83]],
        motorcycle: [[-6.36, 106.82], [-6.357, 106.823], [-6.35, 106.83]],
        foot: [[-6.36, 106.82], [-6.35, 106.83]],
      };
      return {
        ok: true,
        status: 200,
        json: async () => ({
          source: "osrm",
          live_traffic_source: "osrm+tomtom",
          traffic_delay_s: 180,
          route_summary: `2.40 km · 6 min (OSRM ${profile})`,
          points: ptsByMode[profile] || ptsByMode.driving,
          routes: [{ index: 0, points: ptsByMode[profile] || ptsByMode.driving }],
          steps: [{ name: "Jl. Margonda Raya", distance_m: 1400 }],
        }),
      };
    },
    URLSearchParams,
    L: {
      layerGroup: () => ({ clearLayers() {}, addTo() { return this; } }),
      control: () => ({ addTo() {} }),
      DomUtil: { create: () => hudEl },
      DomEvent: { disableClickPropagation() {} },
      polyline: (pts, opts) => ({ pts, opts, addTo() { drawnPolylines.push({ pts, opts }); return this; } }),
      circleMarker: (latlng, opts) => ({
        latlng,
        opts,
        addTo() { drawnMarkers.push({ latlng, opts }); return this; },
        bindTooltip() { return this; },
      }),
    },
  });
  sandbox.window.L = sandbox.L;
  sandbox.globalThis = sandbox;

  loadScript("web/src/core/api_bridge.js", sandbox);
  const routingSrc = loadScript("web/src/cad/map/cad_map_routing.js", sandbox);
  assert.ok(routingSrc.split(/\r?\n/).length <= 350, "cad_map_routing.js must be <= 350 LOC");

  const api = sandbox.ApiBridge || sandbox.window.ApiBridge;
  sandbox.window.ApiBridge = api;
  const fakeMap = { on: (ev, cb) => { mapHandlers[ev] = cb; } };
  sandbox.window.initCadMapRouting(fakeMap);
  assert.equal(typeof mapHandlers.click, "function");

  await sandbox.window.syncCadRouteOverlay(
    { id: "inc-cad-1", lat: -6.35, lng: 106.83, status: "accepted" },
    { latitude: -6.36, longitude: 106.82, responder_name: "Relawan Budi" },
  );
  assert.equal(fetchCalls.length, 3, "Should prefetch driving, motorcycle, foot in parallel");
  assert.ok(fetchCalls.some((u) => u.includes("profile=driving")));
  assert.ok(fetchCalls.some((u) => u.includes("profile=motorcycle")));
  assert.ok(fetchCalls.some((u) => u.includes("profile=foot")));
  assert.ok(hudEl.innerHTML.includes("OSRM + TomTom Live") && hudEl.innerHTML.includes("+3 mnt macet"));

  // Switch to motorcycle & foot -> 0ms cache hit, ZERO extra network calls
  const countBeforeSwitch = fetchCalls.length;
  sandbox.window.setCadRouteMode("motorcycle");
  assert.equal(fetchCalls.length, countBeforeSwitch);
  assert.equal(drawnPolylines.at(-1).opts.color, "#ea580c");
  sandbox.window.setCadRouteMode("foot");
  assert.equal(fetchCalls.length, countBeforeSwitch);
  assert.equal(drawnPolylines.at(-1).opts.color, "#059669");
  assert.equal(drawnPolylines.at(-1).opts.dashArray, undefined);

  // Estimate-only fallback route draws dashed polyline and stays out of route cache
  const estPayload = {
    source: "straight_line_fallback",
    estimate_only: true,
    route_summary: "1.10 km · 2 min (Estimasi)",
    points: [[-6.36, 106.82], [-6.35, 106.83]],
    routes: [{ index: 0, points: [[-6.36, 106.82], [-6.35, 106.83]] }],
    steps: [],
  };
  sandbox.window.drawRoutesOnLayer(sandbox.window.routeState.layer, estPayload, "driving", { lat: -6.36, lng: 106.82 });
  assert.equal(drawnPolylines.at(-1).opts.dashArray, "8, 8");
  assert.equal(drawnPolylines.at(-1).opts.opacity, 0.75);
});

test("CAD Call UI renders honest silent-audio badge when synthetic fallback microphone is active", () => {
  let hostHtml = "";
  const fakeEl = (id) => ({ id, get innerHTML() { return hostHtml; }, set innerHTML(v) { hostHtml = String(v); } });
  const callHost = fakeEl("cad-voice-call-overlay");
  const sandbox = vm.createContext({
    escapeHtml: (s) => String(s ?? ""),
    document: {
      body: { appendChild() {} },
      getElementById: (id) => (id === "cad-voice-call-overlay" ? callHost : null),
      createElement: () => callHost,
    },
  });
  sandbox.globalThis = sandbox;
  sandbox.window = sandbox;
  loadScript("web/src/cad/calls/cad_call_ui.js", sandbox);
  sandbox.CadCallUi.renderCallCard({
    callId: "c1", targetName: "Pelapor Uji", mode: "voice", phase: "active",
    statusText: "00:05", muted: false, speakerOff: false, camOff: true, syntheticAudio: true,
  });
  assert.ok(hostHtml.includes("cad-call-synthetic-badge"));
  assert.ok(hostHtml.includes("Mikrofon nonaktif / stream hening"));
});
