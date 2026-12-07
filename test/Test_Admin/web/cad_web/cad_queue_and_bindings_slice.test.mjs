import { describe, it } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

import "../../../../web/src/cad/cad_formatters.js";
import CadQueueController from "../../../../web/src/cad/queue/cad_queue_controller.js";
import CadTriageBindings from "../../../../web/src/cad/triage/cad_triage_bindings.js";
import DbscanClusterView from "../../../../web/src/cad/triage/dbscan_cluster_view.js";
import CadHitlActions from "../../../../web/src/cad/triage/cad_hitl_actions.js";
import CadWsRouter from "../../../../web/src/cad/socket/cad_ws_router.js";
import Mapper from "../../../../web/src/cad/triage/cad_incident_mapper.js";
import { createFakeBus, installMockDocument } from "../helpers/mock_cad_env.mjs";

describe("Integrate_05 CAD Web: Queue Controller, Triage Bindings, DBSCAN & App Shell", () => {
  it("CadQueueController filters active/archive, priority levels, query & shortcuts cleanly", () => {
    const prevIsLevel = globalThis.isLevelMatching;
    globalThis.isLevelMatching = (urgency, filter) => {
      const u = String(urgency || "").toUpperCase();
      const f = String(filter || "").toUpperCase();
      if (f === "EMERGENCY" || f === "P1") return u === "P1" || u === "EMERGENCY";
      return u === f;
    };
    const dom = installMockDocument(["input-admin-search"]);
    try {
      const list = [
        { id: "INC-1", title: "Api kantin", category: "fire", urgency: "P1", status: "broadcast", locationName: "FT", narrative: "Asap tebal" },
        { id: "INC-2", title: "Selesai", category: "medical", urgency: "P3", status: "resolved", locationName: "FK", narrative: "Aman" },
        { id: "INC-3", title: "Batal", category: "security", urgency: "P4", status: "cancelled", locationName: "FISIP", narrative: "Salah pencet" },
      ];
      assert.equal(CadQueueController.filterIncidents(list, { statusFilter: "active" }).length, 1);
      assert.equal(
        CadQueueController.filterIncidents(
          [...list, { id: "INC-DUP", title: "Duplikat", category: "fire", urgency: "P1", status: "broadcast", deduplicatedInto: "INC-1" }],
          { statusFilter: "active" },
        ).length,
        1,
      );
      assert.equal(CadQueueController.filterIncidents(list, { statusFilter: "archive" }).length, 2);
      assert.equal(CadQueueController.filterIncidents(list, { levelFilter: "Emergency" })[0].id, "INC-1");
      assert.equal(CadQueueController.filterIncidents(list, { query: "asap" })[0].id, "INC-1");

      let selected = "INC-1";
      let modalOpened = 0;
      let renders = 0;
      const state = {
        getFiltered: () => list,
        getSelectedId: () => selected,
        selectById: (id) => { selected = id; },
        setLevelFilter: () => {},
        render: () => { renders += 1; },
        openTriageModal: () => { modalOpened += 1; },
      };

      CadQueueController.handleQueueKeyDown({ key: "j", target: { tagName: "BODY" }, preventDefault: () => {} }, state);
      assert.equal(selected, "INC-2");
      CadQueueController.handleQueueKeyDown({ key: "t", target: { tagName: "BODY" } }, state);
      assert.equal(modalOpened, 1);
      CadQueueController.handleQueueKeyDown({ key: "/", target: { tagName: "BODY" }, preventDefault: () => {} }, state);
      assert.equal(dom.registry.get("input-admin-search").focused, true);
    } finally {
      dom.restore();
      if (prevIsLevel === undefined) delete globalThis.isLevelMatching;
      else globalThis.isLevelMatching = prevIsLevel;
    }
  });

  it("CadTriageBindings wires modal override form and HITL dispatch buttons end-to-end", async () => {
    const dom = installMockDocument([
      "btn-open-triage",
      "btn-cancel-modal",
      "btn-close-modal",
      "triage-override-form",
      "modal-select-urgency",
      "modal-select-category",
      "modal-input-reason",
      "btn-admin-offer",
      "select-offer-volunteer",
      "btn-separate-cluster",
      "btn-admin-resolve",
    ]);

    const prevActions = globalThis.CadHitlActions;
    const prevBus = globalThis.eventBus;
    const prevApi = globalThis.ApiBridge;
    const prevMapper = globalThis.CadIncidentMapper;

    const bus = createFakeBus([
      Mapper.normalizeIncidentFromApi({
        id: "INC-BIND-1",
        title: "SOS Bind",
        category: "sos",
        urgency: "P1",
        cluster_id: "CLS-8",
        latitude: -6.36,
        longitude: 106.82,
      }),
    ]);

    const calls = [];
    globalThis.CadHitlActions = CadHitlActions;
    globalThis.eventBus = bus;
    globalThis.CadIncidentMapper = Mapper;
    globalThis.ApiBridge = {
      correctTriage: async (id, body) => {
        calls.push({ op: "correct", id, body });
        return { id, triage_status: "reviewed", urgency: "P2", ai_category: "security", latitude: -6.36, longitude: 106.82 };
      },
      offerIncident: async (id, vol) => {
        calls.push({ op: "offer", id, vol });
        return { id, offered_to: vol, latitude: -6.36, longitude: 106.82 };
      },
      splitCluster: async (id) => {
        calls.push({ op: "split", id });
        return { id, cluster_id: null, latitude: -6.36, longitude: 106.82 };
      },
      resolveIncidentApi: async (id) => {
        calls.push({ op: "resolve", id });
        return { id, status: "resolved", latitude: -6.36, longitude: 106.82 };
      },
    };

    try {
      let closed = 0;
      let renders = 0;
      CadTriageBindings.bindHitlActionButtons(bus.getIncident("INC-BIND-1"), {
        onOpenModal: () => {},
        onCloseModal: () => { closed += 1; },
        render: () => { renders += 1; },
      });

      dom.registry.get("modal-select-urgency").value = "Urgent";
      dom.registry.get("modal-select-category").value = "Keamanan";
      dom.registry.get("modal-input-reason").value = "Verifikasi operator";
      await dom.registry.get("triage-override-form").onsubmit({ preventDefault: () => {} });
      assert.equal(closed, 1);
      assert.equal(calls[0].body.category, "Keamanan");
      assert.equal(calls[0].body.urgency, "Urgent");
      assert.equal(bus.getIncident("INC-BIND-1").triageStatus, "reviewed");

      dom.registry.get("select-offer-volunteer").value = "ahmad-relawan";
      await dom.registry.get("btn-admin-offer").onclick();
      await dom.registry.get("btn-separate-cluster").onclick();
      await dom.registry.get("btn-admin-resolve").onclick();

      assert.deepEqual(
        calls.map((c) => c.op),
        ["correct", "offer", "split", "resolve"],
      );
      assert.equal(bus.getIncident("INC-BIND-1").status, "resolved");
      assert.ok(renders >= 4);
    } finally {
      dom.restore();
      if (prevActions === undefined) delete globalThis.CadHitlActions;
      else globalThis.CadHitlActions = prevActions;
      if (prevBus === undefined) delete globalThis.eventBus;
      else globalThis.eventBus = prevBus;
      if (prevApi === undefined) delete globalThis.ApiBridge;
      else globalThis.ApiBridge = prevApi;
      if (prevMapper === undefined) delete globalThis.CadIncidentMapper;
      else globalThis.CadIncidentMapper = prevMapper;
    }
  });

  it("DbscanClusterView renders peer cluster narrative & controls cleanly", () => {
    const incA = {
      id: "INC-C1",
      category: "fire",
      locationName: "Kantin FT",
      clusterId: "CLS-10",
      clusterMeta: { eps_meters: 150, window_minutes: 30, max_distance_m: 42, span_minutes: 4.5 },
    };
    const incB = { id: "INC-C2", category: "fire", locationName: "Lab FT", clusterId: "CLS-10" };
    const html = DbscanClusterView.renderInlineDbscanDropdown(incA, [incA, incB]);
    assert.ok(html.includes("Analisis DBSCAN"));
    assert.ok(html.includes("btn-deduplicate-dbscan"));
    assert.ok(html.includes("btn-submit-edit-dbscan"));
    assert.ok(html.includes("42m"));
  });

  it("web/app.js preserves dynamic bootstrap markers & wipes stale demo tickets cleanly", async () => {
    const appCode = fs.readFileSync(path.resolve("web/app.js"), "utf-8");
    assert.ok(appCode.includes("function connectSocket()"));
    assert.ok(appCode.includes("async function hydrateIncidentsFromApi"));

    const bus = createFakeBus([{ id: "DEMO-1", title: "Demo stale" }]);
    const sandbox = {
      window: {
        location: { port: "8000", origin: "http://127.0.0.1:8000" },
        ApiBridge: { fetchIncidents: async () => [] },
        CadIncidentMapper: Mapper,
        __commencysRenderAdmin: () => {},
      },
      eventBus: bus,
      console,
    };
    sandbox.window.window = sandbox.window;
    sandbox.globalThis = sandbox.window;
    vm.createContext(sandbox);
    vm.runInContext(appCode, sandbox);
    await sandbox.window.hydrateIncidentsFromApi();
    assert.equal(bus.getIncidents().length, 0);
  });

  it("CadHitlActions & CadWsRouter support Admin status adjust, triage edit & purge verification", async () => {
    const dom = installMockDocument(["btn-open-triage", "btn-cancel-modal", "btn-close-modal", "btn-admin-resolve", "btn-admin-purge"]);
    const prevActions = globalThis.CadHitlActions, prevBus = globalThis.eventBus, prevApi = globalThis.ApiBridge, prevMapper = globalThis.CadIncidentMapper, prevPrompt = globalThis.prompt;
    const inc = Mapper.normalizeIncidentFromApi({ id: "INC-ADM-1", title: "Kabel Putus", category: "facility", urgency: "P2", status: "acknowledged", latitude: -6.36, longitude: 106.82 });
    const bus = createFakeBus([inc]);
    const calls = [];
    globalThis.CadHitlActions = CadHitlActions;
    globalThis.eventBus = bus;
    globalThis.CadIncidentMapper = Mapper;
    globalThis.prompt = (_msg, def) => def;
    globalThis.ApiBridge = {
      adjustIncidentStatus: async (id, status, reason) => { calls.push({ op: "status", id, status, reason }); return { id, status: "broadcast", urgency: "P2", latitude: -6.36, longitude: 106.82 }; },
      purgeIncident: async (id, reason) => { calls.push({ op: "purge", id, reason }); return { ok: true, purged: true, incident_id: id }; },
      resolveIncidentApi: async (id) => ({ id, status: "resolved", latitude: -6.36, longitude: 106.82 }),
    };

    try {
      const adj = await CadHitlActions.adjustStatus("INC-ADM-1", "broadcast", "Siarkan segera");
      assert.equal(adj.ok, true);
      assert.equal(bus.getIncident("INC-ADM-1").status, "broadcast");

      CadTriageBindings.bindHitlActionButtons(bus.getIncident("INC-ADM-1"), { render: () => {} });
      await dom.registry.get("btn-admin-purge").onclick();
      assert.equal(bus.getIncident("INC-ADM-1"), null);
      assert.deepEqual(calls.map((c) => c.op), ["status", "purge"]);

      const wsBus = createFakeBus([
        Mapper.normalizeIncidentFromApi({ id: "INC-WS-1", title: "Satu", urgency: "P1", status: "broadcast", latitude: -6.36, longitude: 106.82 }),
        Mapper.normalizeIncidentFromApi({ id: "INC-WS-2", title: "Dua", urgency: "P2", status: "acknowledged", latitude: -6.37, longitude: 106.83 }),
      ]);
      const prevExpanded = globalThis.expandedTicketIds;
      const prevSelected = globalThis.selectedIncidentId;
      globalThis.expandedTicketIds = new Set(["INC-WS-1", "INC-WS-2"]);
      globalThis.selectedIncidentId = "INC-WS-1";
      let wsRenders = 0;
      try {
        assert.equal(CadWsRouter.routeWsMessage({ type: "incident.purged", id: "INC-WS-1" }, { bus: wsBus, mapper: Mapper, renderFn: () => { wsRenders += 1; } }), true);
        assert.equal(wsBus.getIncident("INC-WS-1"), null);
        assert.equal(globalThis.expandedTicketIds.has("INC-WS-1"), false);
        assert.equal(globalThis.selectedIncidentId, null);

        globalThis.selectedIncidentId = "INC-WS-2";
        assert.equal(CadWsRouter.routeWsMessage({ type: "incident.cancelled", id: "INC-WS-2", purged: true }, { bus: wsBus, mapper: Mapper, renderFn: () => { wsRenders += 1; } }), true);
        assert.equal(wsBus.getIncident("INC-WS-2"), null);
        assert.equal(globalThis.selectedIncidentId, null);
        assert.equal(wsRenders, 2);
      } finally {
        globalThis.expandedTicketIds = prevExpanded;
        globalThis.selectedIncidentId = prevSelected;
      }
    } finally {
      dom.restore();
      globalThis.CadHitlActions = prevActions; globalThis.eventBus = prevBus;
      globalThis.ApiBridge = prevApi; globalThis.CadIncidentMapper = prevMapper;
      globalThis.prompt = prevPrompt;
    }
  });
});
