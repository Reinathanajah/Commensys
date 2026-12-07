import { describe, it } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const ROOT = path.resolve(process.cwd());
const sanitize = require(path.join(ROOT, "web/src/core/sanitize.js"));

function loadLocationContext(extra = {}) {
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
    "web/src/cad/queue/cad_location_filter_view.js",
    "web/src/cad/queue/cad_auto_locate.js",
    "web/src/cad/queue/cad_location_spatial.js",
    "web/src/cad/queue/cad_location_filter_bindings.js",
    "web/src/cad/queue/cad_queue_controller.js",
    "web/src/cad/cards/cad_inline_forms.js",
    "web/src/cad/cad_cards.js",
    "web/src/cad/shell/cad_workspace_views.js",
  ]) {
    vm.runInContext(fs.readFileSync(path.join(ROOT, rel), "utf-8"), ctx);
  }
  Object.assign(ctx, extra);
  return ctx;
}

describe("CAD Seamless Location + Auto-Locate & Radius Spatial Filter", () => {
  it("renders Auto-Locate + Radius (2/5/10/15 km), enforces mutual exclusion, and strips underline on value", () => {
    const ctx = loadLocationContext();
    const html = ctx.renderQueueColumn([], null, []);
    assert.ok(html.includes('id="btn-auto-locate"') && html.includes("Auto-Locate"));
    for (const lbl of ["2 km", "5 km", "10 km", "15 km"]) assert.ok(html.includes(lbl), `Missing ${lbl}`);
    assert.ok(!html.includes("100 km"));
    assert.ok(html.includes('id="select-filter-radius" class="cad-loc-select is-dimmed" aria-label="Radius" disabled'));

    ctx.cadLocationFilter.provinceId = "32";
    ctx.cadLocationFilter.provinceName = "Jawa Barat";
    const leftHtml = ctx.renderLocationRadiusPanel(ctx.cadLocationFilter);
    assert.ok(leftHtml.includes('id="select-filter-provinsi" class="cad-loc-select has-value"'));
    assert.ok(leftHtml.includes('id="btn-auto-locate"') && leftHtml.includes('disabled aria-disabled="true"'));
    assert.ok(leftHtml.includes('id="select-filter-radius" class="cad-loc-select is-dimmed" aria-label="Radius" disabled'));

    ctx.cadLocationFilter.provinceId = "";
    ctx.cadLocationFilter.autoLocateEnabled = true;
    ctx.cadLocationFilter.radiusM = "5000";
    const autoHtml = ctx.renderLocationRadiusPanel(ctx.cadLocationFilter);
    assert.ok(autoHtml.includes("cad-autolocate-box is-checked"));
    assert.ok(autoHtml.includes('id="select-filter-radius" class="cad-loc-select has-value"'));
    assert.ok(autoHtml.includes('id="select-filter-kota" class="cad-loc-select is-dimmed" aria-label="Kota" disabled'));
    const css = fs.readFileSync(path.join(ROOT, "web/styles.css"), "utf-8");
    assert.match(css, /\.cad-loc-select\.has-value[\s\S]*?border-bottom-color:\s*transparent[\s\S]*?box-shadow:\s*none/);
  });

  it("toggles Auto-Locate -> defaults 5 km, fetches global Active+Archive tickets, and counts 0 Archive when absent", async () => {
    const els = new Map();
    for (const id of ["select-filter-provinsi", "select-filter-kota", "select-filter-kecamatan", "select-filter-kelurahan", "select-filter-radius", "btn-auto-locate"]) {
      els.set(id, { id, value: "", onclick: null, onchange: null });
    }
    let replaced = [];
    const fetchCalls = [], renderCalls = [];

    const ctx = loadLocationContext({
      document: { getElementById: (id) => els.get(id) || null },
      navigator: { geolocation: { getCurrentPosition: (ok) => ok({ coords: { latitude: -6.364, longitude: 106.828, accuracy: 20 } }) } },
      CadIncidentMapper: { normalizeIncidentFromApi: (t) => ({ id: t.id, lat: t.latitude, lng: t.longitude, urgency: "Normal", status: t.status }) },
      eventBus: { replaceIncidents: (rows) => { replaced = rows; } },
      render: (opts) => renderCalls.push(opts),
      ApiBridge: {
        fetchWilayahProvinces: async () => ({ items: [{ id: "32", name: "Jawa Barat" }] }),
        fetchWilayahRegencies: async () => ({ items: [] }),
        autoLocateDevice: async (b) => ({ resolved: true, lat: b.browser_lat, lng: b.browser_lng, accuracy_m: b.browser_accuracy_m, source: "w3c_browser_geolocation", label: "Beji, Depok" }),
        fetchIncidents: async (p = {}) => {
          fetchCalls.push(p);
          if (!p.center_lat) return [{ id: "ALL-1", status: "broadcast" }, { id: "ALL-ARCH", status: "resolved" }];
          if (Number(p.radius_m) === 5000) return [{ id: "NEAR-ACT", status: "broadcast", latitude: -6.364, longitude: 106.828 }];
          return [{ id: "NEAR-ACT", status: "broadcast", latitude: -6.364, longitude: 106.828 }, { id: "NEAR-ARCH", status: "cancelled", latitude: -6.41, longitude: 106.85 }];
        },
      },
    });

    ctx.bindLocationFilterEvents();
    await els.get("btn-auto-locate").onclick();
    assert.equal(ctx.cadLocationFilter.autoLocateEnabled, true);
    assert.equal(ctx.cadLocationFilter.radiusM, "5000");
    assert.equal(Number(fetchCalls.at(-1).radius_m), 5000);
    assert.equal(renderCalls.at(-1).focusLocation.radiusM, 5000);
    assert.equal(ctx.CadQueueController.filterIncidents(replaced, { statusFilter: "active" }).length, 1);
    assert.equal(ctx.CadQueueController.filterIncidents(replaced, { statusFilter: "archive" }).length, 0);

    await els.get("select-filter-radius").onchange({ target: { value: "10000" } });
    assert.equal(Number(fetchCalls.at(-1).radius_m), 10000);
    assert.equal(ctx.CadQueueController.filterIncidents(replaced, { statusFilter: "archive" }).length, 1);

    await els.get("btn-auto-locate").onclick();
    assert.equal(ctx.cadLocationFilter.autoLocateEnabled, false);
    assert.equal(ctx.cadLocationFilter.radiusM, "");
    assert.deepEqual(JSON.parse(JSON.stringify(fetchCalls.at(-1))), {});
    assert.equal(replaced.length, 2);
  });
});
