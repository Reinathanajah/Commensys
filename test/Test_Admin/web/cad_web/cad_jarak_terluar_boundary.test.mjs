import { describe, it } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const ROOT = path.resolve(process.cwd());
const sanitize = require(path.join(ROOT, "web/src/core/sanitize.js"));

function loadSubCityCtx(extra = {}) {
  const ctx = {
    console, Math, Number, String, Array, Map, Set, Date, JSON, Promise, setTimeout, clearTimeout,
    escapeHtml: sanitize.escapeHtml,
    sanitizeUrl: sanitize.sanitizeUrl,
    iconSvg: (n, cls = "") => `<svg data-icon="${n}" class="${cls}"></svg>`,
    CAD_SCRIPTS_BASE: true,
    activeStatusFilter: "all",
    activeLevelFilter: "all",
    searchQuery: "",
    expandedTicketIds: new Set(),
    editingLevelTicketIds: new Set(),
    editingStatusTicketIds: new Set(),
    editingDbscanTicketIds: new Set(),
    editingPurgeTicketIds: new Set(),
  };
  ctx.window = ctx;
  ctx.globalThis = ctx;
  vm.createContext(ctx);
  for (const rel of [
    "web/src/cad/shell/cad_state.js",
    "web/src/cad/shell/cad_motion.js",
    "web/src/cad/queue/cad_location_filter_view.js",
    "web/src/cad/queue/cad_auto_locate.js",
    "web/src/cad/queue/cad_location_spatial.js",
    "web/src/cad/queue/cad_location_filter_bindings.js",
    "web/src/cad/map/cad_map_overlays.js",
    "web/src/cad/map/cad_map_controls.js",
  ]) {
    vm.runInContext(fs.readFileSync(path.join(ROOT, rel), "utf-8"), ctx);
  }
  Object.assign(ctx, extra);
  return ctx;
}

describe("CAD Jarak Terluar + Polygon Outer Boundary Enforcement", () => {
  it("omits Jarak Terluar for Provinsi/Kota and enforces mandatory red asterisk when Kecamatan/Kelurahan selected", () => {
    const ctx = loadSubCityCtx();
    ctx.cadLocationFilter.provinceId = "32";
    ctx.cadLocationFilter.regencyId = "32.76";
    const cityHtml = ctx.renderLocationRadiusPanel(ctx.cadLocationFilter);
    assert.ok(!cityHtml.includes("select-filter-jarak-terluar"));
    assert.ok(!cityHtml.includes("cad-loc-required-dot"));

    ctx.cadLocationFilter.districtId = "32.76.06";
    ctx.cadLocationFilter.districtName = "Beji";
    const kecHtml = ctx.renderLocationRadiusPanel(ctx.cadLocationFilter);
    assert.ok(kecHtml.includes('id="select-filter-jarak-terluar"'));
    assert.ok(kecHtml.includes("cad-loc-required-dot"));
    for (const lbl of ["2 km", "5 km", "10 km"]) assert.ok(kecHtml.includes(lbl));
    assert.ok(!kecHtml.includes('id="select-filter-jarak-terluar" class="cad-loc-select has-value"'));

    ctx.cadLocationFilter.outerDistanceM = "5000";
    const filledHtml = ctx.renderLocationRadiusPanel(ctx.cadLocationFilter);
    assert.ok(filledHtml.includes('id="select-filter-jarak-terluar" class="cad-loc-select has-value"'));
  });

  it("holds incident count fetch until Jarak Terluar is picked, then sends region_code polygon tolerance & draws polygon", async () => {
    const els = new Map();
    for (const id of ["select-filter-provinsi", "select-filter-kota", "select-filter-kecamatan", "select-filter-kelurahan", "select-filter-radius", "select-filter-jarak-terluar", "btn-auto-locate"]) {
      els.set(id, { id, value: "", onclick: null, onchange: null });
    }
    const fetchCalls = [], polygonsDrawn = [], circlesDrawn = [], renderCalls = [], tooltips = [];
    const sampleRing = [[-6.365, 106.81], [-6.365, 106.85], [-6.375, 106.85], [-6.375, 106.81], [-6.365, 106.81]];
    const fakeLayer = { clearLayers: () => {}, addTo: () => fakeLayer };
    const clearBtns = [
      { getAttribute: (k) => (k === "data-clear-level" ? "regency" : null), onclick: null },
      { getAttribute: (k) => (k === "data-clear-level" ? "province" : null), onclick: null },
    ];

    const ctx = loadSubCityCtx({
      document: {
        getElementById: (id) => els.get(id) || null,
        querySelectorAll: (sel) => (sel === ".btn-clear-loc-field" ? clearBtns : []),
      },
      L: {
        polygon: (rings, opts) => { polygonsDrawn.push({ rings, opts }); return { addTo: () => ({ bindTooltip: (t) => { tooltips.push(t); } }) }; },
        circle: (center, opts) => { circlesDrawn.push({ center, opts }); return { addTo: () => ({ bindTooltip: (t) => { tooltips.push(t); } }) }; },
        circleMarker: () => ({ addTo: () => ({ bindTooltip: () => {} }) }),
      },
      CadIncidentMapper: { normalizeIncidentFromApi: (t) => ({ id: t.id, lat: t.latitude, lng: t.longitude, urgency: "Normal", status: t.status || "broadcast" }) },
      eventBus: { replaceIncidents: () => {} },
      render: (opts) => renderCalls.push(opts),
      ApiBridge: {
        fetchWilayahProvinces: async () => ({ items: [{ id: "32", name: "Jawa Barat" }] }),
        fetchWilayahRegencies: async () => ({ items: [{ id: "32.76", parent_id: "32", name: "Kota Depok" }] }),
        fetchWilayahDistricts: async () => ({ items: [{ id: "32.76.06", name: "Beji", lat: -6.37, lng: 106.83 }] }),
        fetchWilayahVillages: async () => ({ items: [{ id: "32.76.06.1003", name: "Pondok Cina", lat: -6.37, lng: 106.83 }] }),
        resolveWilayahScope: async (p) => ({
          resolved: true, level: p.village_id ? "village" : "district", label: "Pondok Cina",
          lat: -6.37, lng: 106.83, zoom: 13, boundary_rings: [sampleRing], bbox: [-6.375, 106.81, -6.365, 106.85],
        }),
        fetchIncidents: async (p = {}) => { fetchCalls.push(p); return [{ id: "EDGE-1", latitude: -6.37, longitude: 106.849 }]; },
      },
    });

    ctx.cadLocationFilter.provinces = [{ id: "32", name: "Jawa Barat" }];
    ctx.cadLocationFilter.regencies = [{ id: "32.76", parent_id: "32", name: "Kota Depok" }];
    ctx.cadLocationFilter.provinceId = "32"; ctx.cadLocationFilter.regencyId = "32.76";
    ctx.cadLocationFilter.districts = [{ id: "32.76.06", name: "Beji", lat: -6.37, lng: 106.83 }];
    ctx.cadLocationFilter.initialized = true;

    ctx.bindLocationFilterEvents();
    await els.get("select-filter-kecamatan").onchange({ target: { value: "32.76.06" } });
    // Critical: incident count fetch MUST NOT fire until Jarak Terluar is chosen!
    assert.equal(fetchCalls.length, 0);
    assert.ok(ctx.cadLocationFilter.boundaryRings.length === 1);
    assert.ok(renderCalls.at(-1).focusLocation.bbox.length === 4);

    await els.get("select-filter-jarak-terluar").onchange({ target: { value: "5000" } });
    assert.equal(fetchCalls.length, 1);
    assert.equal(fetchCalls[0].region_code, "32.76.06");
    assert.equal(Number(fetchCalls[0].radius_m), 5000);

    ctx.renderLocationRadiusOverlay(fakeLayer, ctx.cadLocationFilter);
    assert.equal(polygonsDrawn.length, 1);
    assert.equal(polygonsDrawn[0].opts.stroke, false);
    assert.equal(polygonsDrawn[0].opts.weight, 0);
    assert.equal(polygonsDrawn[0].opts.fillColor, "#dc2626");
    assert.equal(circlesDrawn.length, 1);
    assert.equal(circlesDrawn[0].opts.stroke, false);
    assert.equal(circlesDrawn[0].opts.weight, 0);
    assert.equal(circlesDrawn[0].opts.dashArray, undefined);
    assert.equal(circlesDrawn[0].opts.fillColor, "#2563eb");
    assert.equal(tooltips.some((t) => String(t).includes("Batas Wilayah:")), false);
    assert.equal(tooltips.some((t) => String(t).includes("·")), false);
    assert.ok(tooltips.some((t) => String(t).includes("#dc2626") && String(t).includes("5 km")));

    // Placeholder '-' for Provinsi & 1-click clear for Kota/Provinsi
    const emptyPanel = ctx.renderLocationRadiusPanel({});
    assert.ok(emptyPanel.includes('<option value="">-</option>'));
    await clearBtns[0].onclick();
    assert.equal(ctx.cadLocationFilter.regencyId, "");
    assert.equal(ctx.cadLocationFilter.provinceId, "32");
    await clearBtns[1].onclick();
    assert.equal(ctx.cadLocationFilter.provinceId, "");

    // Exclusive accordion close-before-open
    const exp = new Set(["R1"]);
    await ctx.CadMotion.toggleExclusiveAccordion("R2", exp, "report", () => {});
    assert.deepEqual([...exp], ["R2"]);
    await ctx.CadMotion.toggleExclusiveAccordion("R2", exp, "report", () => {});
    assert.deepEqual([...exp], []);
  });
});
