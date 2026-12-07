import { describe, it } from "node:test";
import assert from "node:assert/strict";

import ApiBridge from "../../../../web/src/core/api_bridge.js";
import Mapper from "../../../../web/src/cad/triage/cad_incident_mapper.js";
import CadHitlPanel from "../../../../web/src/cad/triage/cad_hitl_panel.js";
import CadHitlActions from "../../../../web/src/cad/triage/cad_hitl_actions.js";
import CadWsClient from "../../../../web/src/cad/socket/cad_ws_client.js";
import { createFakeBus } from "../helpers/mock_cad_env.mjs";

describe("Integrate_05 CAD Web: HITL Panel, REST-First Actions & WS Client", () => {
  it("renders distinct badges & HITL guard controls for pending/fallback/reviewed/completed", () => {
    assert.ok(CadHitlPanel.getTriageStatusBadge({ triageStatus: "pending" }).includes('data-hitl-state="pending"'));
    assert.ok(CadHitlPanel.getTriageStatusBadge({ triageStatus: "fallback" }).includes('data-hitl-state="fallback"'));
    assert.ok(CadHitlPanel.getTriageStatusBadge({ triageStatus: "reviewed" }).includes('data-hitl-state="reviewed"'));
    assert.ok(CadHitlPanel.getTriageStatusBadge({ triageStatus: "completed" }).includes('data-hitl-state="completed"'));

    const pendingCtrl = CadHitlPanel.renderHitlDispatchControls({
      id: "INC-P1",
      triageStatus: "pending",
      clusterId: "CLS-1",
    });
    assert.ok(pendingCtrl.includes("Menunggu analisis Laya atau koreksi manual operator"));
    assert.ok(pendingCtrl.includes('id="btn-admin-offer"'));
    assert.ok(pendingCtrl.includes('id="btn-separate-cluster"'));
    assert.ok(pendingCtrl.includes('id="btn-open-triage"'));

    const noClusterCtrl = CadHitlPanel.renderHitlDispatchControls({
      id: "INC-P2",
      triageStatus: "completed",
      clusterId: null,
    });
    assert.ok(!noClusterCtrl.includes('id="btn-separate-cluster"'));
  });

  it("CadHitlActions mutates local state ONLY on 2xx and never fakes 409/403 responses", async () => {
    const initial = Mapper.normalizeIncidentFromApi({
      id: "INC-ACT-1",
      title: "SOS Kantin",
      category: "sos",
      urgency: "P1",
      latitude: -6.36,
      longitude: 106.82,
      triage_status: "pending",
      cluster_id: "CLS-9",
    });
    const bus = createFakeBus([initial]);
    const toasts = [];
    let renders = 0;

    const deps = {
      bus,
      mapper: Mapper,
      showToast: (msg, lvl) => toasts.push({ msg, lvl }),
      render: () => { renders += 1; },
      api: {
        offerIncident: async () => {
          throw new ApiBridge.ApiHttpError(409, "HITL active: pending triage.");
        },
        correctTriage: async (id) => ({
          id,
          title: "SOS Kantin",
          category: "sos",
          ai_category: "fire",
          urgency: "P1",
          triage_status: "reviewed",
          needs_review: false,
          cluster_id: "CLS-9",
          latitude: -6.36,
          longitude: 106.82,
        }),
        splitCluster: async (id) => ({
          id,
          title: "SOS Kantin",
          category: "sos",
          ai_category: "fire",
          urgency: "P1",
          triage_status: "reviewed",
          cluster_id: null,
          latitude: -6.36,
          longitude: 106.82,
        }),
        resolveIncidentApi: async (id) => ({
          id,
          title: "SOS Kantin",
          category: "sos",
          status: "resolved",
          triage_status: "reviewed",
          latitude: -6.36,
          longitude: 106.82,
        }),
      },
    };

    const blockedOffer = await CadHitlActions.offer("INC-ACT-1", "ahmad-relawan", "", deps);
    assert.equal(blockedOffer.ok, false);
    assert.equal(blockedOffer.status, 409);
    assert.equal(bus.getIncident("INC-ACT-1").offeredTo, null);
    assert.ok(toasts.some((t) => t.lvl === "error" && t.msg.includes("HITL Aktif")));

    const corr = await CadHitlActions.correct("INC-ACT-1", { urgency: "Emergency", category: "Kebakaran", reason: "OK" }, deps);
    assert.equal(corr.ok, true);
    assert.equal(bus.getIncident("INC-ACT-1").triageStatus, "reviewed");

    const spl = await CadHitlActions.split("INC-ACT-1", "Split", deps);
    assert.equal(spl.ok, true);
    assert.equal(bus.getIncident("INC-ACT-1").clusterId, null);

    const res = await CadHitlActions.resolve("INC-ACT-1", "Done", deps);
    assert.equal(res.ok, true);
    assert.equal(bus.getIncident("INC-ACT-1").status, "resolved");
    assert.equal(renders, 3);
  });

  it("CadWsClient handles port 1880 resolution, token query, live frames, and clean disconnect", async () => {
    const origLocation = globalThis.location;
    const origSessionStorage = globalThis.sessionStorage;
    const origTelemetryBridge = globalThis.CadTelemetryBridge;
    globalThis.location = { port: "1880", origin: "http://127.0.0.1:1880" };
    let storedSec = "";
    globalThis.sessionStorage = {
      getItem: (k) => (k === "commensys_admin_sec_v1" ? storedSec : null),
    };
    let presenceCalls = 0;
    globalThis.CadTelemetryBridge = {
      applyTelemetryFrame: () => { presenceCalls += 1; },
    };
    try {
      assert.equal(CadWsClient.resolveWsUrl(""), "ws://127.0.0.1:8000/ws/alerts?surface=admin_web");
      storedSec = JSON.stringify({ token: "jwt-token-abc" });
      assert.equal(
        CadWsClient.resolveWsUrl(""),
        "ws://127.0.0.1:8000/ws/alerts?token=jwt-token-abc&surface=admin_web",
      );
      globalThis.COMMENCYS_WS_BASE = "wss://api.commensys.my.id/";
      assert.equal(
        CadWsClient.resolveWsUrl(""),
        "wss://api.commensys.my.id/ws/alerts?token=jwt-token-abc&surface=admin_web",
      );
      delete globalThis.COMMENCYS_WS_BASE;

      const inc = Mapper.normalizeIncidentFromApi({
        id: "INC-WS-99",
        title: "SOS",
        category: "sos",
        urgency: "P1",
        latitude: -6.36,
        longitude: 106.82,
        triage_status: "pending",
      });
      const bus = createFakeBus([inc]);
      let sosCalls = 0;
      let hydrateCalls = 0;
      let renderCalls = 0;

      const ctx = {
        bus,
        mapper: Mapper,
        onSos: () => { sosCalls += 1; },
        hydrateFn: () => { hydrateCalls += 1; },
        renderFn: () => { renderCalls += 1; },
      };

      CadWsClient.handleWsMessage({ type: "incident.sos", id: "INC-WS-99" }, ctx);
      CadWsClient.handleWsMessage(
        { type: "incident.ai_updated", id: "INC-WS-99", triage_status: "completed", ai_category: "medical" },
        ctx,
      );
      CadWsClient.handleWsMessage({ type: "telemetry.presence_updated" }, ctx);

      assert.equal(sosCalls, 1);
      assert.equal(presenceCalls, 1);
      assert.equal(bus.getIncident("INC-WS-99").aiCategory, "medical");
      assert.ok(renderCalls >= 1);

      await new Promise((r) => setTimeout(r, 150));
      assert.equal(hydrateCalls, 1);
    } finally {
      CadWsClient.disconnect();
      if (origTelemetryBridge === undefined) delete globalThis.CadTelemetryBridge;
      else globalThis.CadTelemetryBridge = origTelemetryBridge;
      if (origLocation === undefined) delete globalThis.location;
      else globalThis.location = origLocation;
      if (origSessionStorage === undefined) delete globalThis.sessionStorage;
      else globalThis.sessionStorage = origSessionStorage;
    }
  });
});
