import { describe, it } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

import ApiBridge from "../../../../web/src/core/api_bridge.js";
import Mapper from "../../../../web/src/cad/triage/cad_incident_mapper.js";
import CadWsClient from "../../../../web/src/cad/socket/cad_ws_client.js";
import CadHitlActions from "../../../../web/src/cad/triage/cad_hitl_actions.js";
import CadHitlPanel from "../../../../web/src/cad/triage/cad_hitl_panel.js";

function createFakeBus(initial = []) {
  let incidents = [...initial];
  const emitted = [];
  return {
    getIncidents: () => [...incidents],
    getIncident: (id) => incidents.find((i) => i.id === id) || null,
    replaceIncidents: (next) => {
      incidents = [...next];
    },
    emit: (ev, data) => emitted.push({ ev, data }),
    emitted,
  };
}

describe("Bagian 05 Admin Web CAD: ApiBridge, Mapper, WS Frame Router & HITL Guard", () => {
  it("ApiBridge maps Indonesian aliases and propagates real HTTP 409 HITL rejection", async () => {
    assert.equal(ApiBridge.toBackendCategory("Kebakaran"), "fire");
    assert.equal(ApiBridge.toBackendUrgency("Emergency"), "P1");

    const origFetch = globalThis.fetch;
    globalThis.fetch = async (url, opts) => {
      if (url.endsWith("/offer")) {
        return {
          ok: false,
          status: 409,
          json: async () => ({
            detail: "Waiting for Laya triage analysis or manual admin correction (HITL active).",
          }),
        };
      }
      return {
        ok: true,
        status: 200,
        json: async () => ({ id: "INC-1", url, body: JSON.parse(opts.body) }),
      };
    };

    try {
      await assert.rejects(
        () => ApiBridge.offerIncident("INC-1", "ahmad-relawan"),
        (err) => err instanceof ApiBridge.ApiHttpError && err.status === 409,
      );
      const corrected = await ApiBridge.correctTriage("INC-1", {
        urgency: "Emergency",
        category: "Kebakaran",
        reason: "Konfirmasi visual",
      });
      assert.equal(corrected.body.ai_category, "fire");
      assert.equal(corrected.body.urgency, "P1");
    } finally {
      globalThis.fetch = origFetch;
    }
  });

  it("normalizeIncidentFromApi maps full Laya/coarse/cluster payload & merges WS lifecycle frames", () => {
    const mapped = Mapper.normalizeIncidentFromApi({
      id: "INC-L1",
      title: "SOS",
      description: "Asap tebal",
      category: "sos",
      urgency: "P1",
      approx_latitude: -6.36,
      approx_longitude: 106.82,
      location_precision: "coarse",
      triage_status: "pending",
      needs_review: true,
      cluster_id: "CLS-9",
      laya_advice: { confidence: 0.88, rationale: "Triage awal" },
    });
    assert.equal(mapped.lat, -6.36);
    assert.equal(mapped.lng, 106.82);
    assert.equal(mapped.locationPrecision, "coarse");
    assert.equal(mapped.triageStatus, "pending");
    assert.equal(mapped.clusterId, "CLS-9");

    const afterAi = Mapper.mergeWsFrameIntoIncident(mapped, {
      type: "incident.ai_updated",
      id: "INC-L1",
      triage_status: "completed",
      ai_category: "fire",
      ai_confidence: 0.94,
      ai_model_version: "laya-0.4-private",
      laya_advice: { confidence: 0.94, rationale: "Kebakaran dikonfirmasi Laya." },
    });
    assert.equal(afterAi.triageStatus, "completed");
    assert.equal(afterAi.aiCategory, "fire");
    assert.equal(afterAi.aiModelVersion, "laya-0.4-private");
    assert.equal(afterAi.lat, -6.36);

    const afterSplit = Mapper.mergeWsFrameIntoIncident(afterAi, {
      type: "incident.cluster_split",
      id: "INC-L1",
    });
    assert.equal(afterSplit.clusterId, null);
  });

  it("CadWsClient routes real backend frames and resolves port 1880 WS endpoint cleanly", async () => {
    globalThis.location = { port: "1880", origin: "http://127.0.0.1:1880" };
    const wsUrl = CadWsClient.resolveWsUrl("");
    assert.equal(wsUrl, "ws://127.0.0.1:8000/ws/alerts?surface=admin_web");

    const initial = Mapper.normalizeIncidentFromApi({
      id: "INC-WS-1",
      title: "SOS",
      category: "sos",
      urgency: "P1",
      latitude: -6.361,
      longitude: 106.821,
      triage_status: "pending",
    });
    const bus = createFakeBus([initial]);
    let sosTriggered = 0;
    let hydrateScheduled = 0;
    let renderCount = 0;

    CadWsClient.handleWsMessage(
      { type: "incident.sos", id: "INC-WS-1" },
      {
        bus,
        mapper: Mapper,
        onSos: () => { sosTriggered += 1; },
        hydrateFn: () => { hydrateScheduled += 1; },
        renderFn: () => { renderCount += 1; },
      },
    );
    assert.equal(sosTriggered, 1);

    CadWsClient.handleWsMessage(
      {
        type: "incident.ai_updated",
        id: "INC-WS-1",
        triage_status: "completed",
        ai_category: "medical",
        ai_confidence: 0.91,
      },
      {
        bus,
        mapper: Mapper,
        hydrateFn: () => { hydrateScheduled += 1; },
        renderFn: () => { renderCount += 1; },
      },
    );
    assert.equal(bus.getIncident("INC-WS-1").triageStatus, "completed");
    assert.equal(bus.getIncident("INC-WS-1").aiCategory, "medical");
    assert.ok(renderCount >= 1);

    await new Promise((r) => setTimeout(r, 150));
    assert.equal(hydrateScheduled, 1);
    CadWsClient.disconnect();
  });

  it("CadHitlActions never fakes local state on 409 HITL block & updates after backend 200", async () => {
    const ticket = Mapper.normalizeIncidentFromApi({
      id: "INC-HITL-1",
      title: "SOS",
      category: "sos",
      urgency: "P1",
      latitude: -6.36,
      longitude: 106.82,
      triage_status: "pending",
      needs_review: true,
    });
    const bus = createFakeBus([ticket]);
    const toasts = [];
    const mockApi = {
      offerIncident: async () => {
        throw new ApiBridge.ApiHttpError(409, "Waiting for Laya triage analysis (HITL active).");
      },
      correctTriage: async (id, payload) => ({
        id,
        title: "SOS",
        category: "sos",
        ai_category: "fire",
        urgency: payload.urgency === "Emergency" ? "P1" : "P2",
        triage_status: "reviewed",
        needs_review: false,
        latitude: -6.36,
        longitude: 106.82,
      }),
    };

    const failed = await CadHitlActions.offer("INC-HITL-1", "ahmad-relawan", "", {
      api: mockApi,
      bus,
      mapper: Mapper,
      showToast: (msg, lvl) => toasts.push({ msg, lvl }),
      render: () => {},
    });
    assert.equal(failed.ok, false);
    assert.equal(failed.status, 409);
    // Honest state check: offeredTo MUST remain null on backend rejection!
    assert.equal(bus.getIncident("INC-HITL-1").offeredTo, null);
    assert.ok(toasts.some((t) => t.lvl === "error" && t.msg.includes("HITL")));

    const pendingHtml = CadHitlPanel.renderHitlDispatchControls(bus.getIncident("INC-HITL-1"));
    assert.ok(pendingHtml.includes('data-hitl-state="pending"'));

    const corrected = await CadHitlActions.correct(
      "INC-HITL-1",
      { urgency: "Urgent", category: "Kebakaran", reason: "Verified" },
      {
        api: mockApi,
        bus,
        mapper: Mapper,
        showToast: (msg, lvl) => toasts.push({ msg, lvl }),
        render: () => {},
      },
    );
    assert.equal(corrected.ok, true);
    assert.equal(bus.getIncident("INC-HITL-1").triageStatus, "reviewed");

    const reviewedHtml = CadHitlPanel.renderHitlDispatchControls(bus.getIncident("INC-HITL-1"));
    assert.ok(reviewedHtml.includes('data-hitl-state="reviewed"'));
  });

  it("web/app.js preserves required smoke markers & clears stale demo rows when backend returns []", async () => {
    const appPath = path.resolve("web/app.js");
    const appCode = fs.readFileSync(appPath, "utf-8");
    assert.ok(appCode.includes("function connectSocket()"));
    assert.ok(appCode.includes("async function responderAction"));
    assert.ok(appCode.includes("async function resolveIncident"));

    const bus = createFakeBus([{ id: "DEMO-1", title: "Fake demo" }]);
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
});
