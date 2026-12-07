import { describe, it } from "node:test";
import assert from "node:assert/strict";

import { createRequire } from "node:module";
import ApiBridge from "../../../../web/src/core/api_bridge.js";
import Mapper from "../../../../web/src/cad/triage/cad_incident_mapper.js";

const require = createRequire(import.meta.url);

describe("Integrate_05 CAD Web: ApiBridge & CadIncidentMapper", () => {
  it("maps Indonesian/UI aliases accurately and delegates to SecurityClient when loaded", async () => {
    assert.equal(ApiBridge.toBackendCategory("Kebakaran"), "fire");
    assert.equal(ApiBridge.toBackendCategory("Medis"), "medical");
    assert.equal(ApiBridge.toBackendCategory("Keamanan"), "security");
    assert.equal(ApiBridge.toBackendCategory("Kecelakaan"), "accident");
    assert.equal(ApiBridge.toBackendCategory("Fasilitas"), "facility");
    assert.equal(ApiBridge.toBackendUrgency("Emergency"), "P1");
    assert.equal(ApiBridge.toBackendUrgency("Urgent"), "P2");
    assert.equal(ApiBridge.toBackendUrgency("Moderate"), "P3");
    assert.equal(ApiBridge.toBackendUrgency("Normal"), "P4");

    const calls = [];
    const origSec = globalThis.CommensysSecurity;
    globalThis.CommensysSecurity = {
      secureFetch: async (url, opts) => {
        calls.push({ url, opts });
        return { ok: true, status: 200, json: async () => ({ items: [], status: "ok" }) };
      },
    };
    try {
      await ApiBridge.fetchReviewQueue();
      await ApiBridge.recomputeClusters({ epsMeters: 200, windowMinutes: 45, minSamples: 2 });
      await ApiBridge.deduplicateCluster("INC-1", ["INC-2"]);
      await ApiBridge.splitCluster("INC-1", "Split manual");
      await ApiBridge.unmaskContact("INC-1");
      await ApiBridge.correctTriage("INC-1", { category: "Keamanan", urgency: "Urgent", reason: "F045-82" });
      assert.equal(calls[0].url, "/api/review-queue");
      assert.equal(calls[1].url, "/api/clusters/recompute");
      assert.equal(calls[2].url, "/api/incidents/INC-1/deduplicate");
      assert.equal(calls[3].url, "/api/incidents/INC-1/split");
      assert.equal(calls[4].url, "/api/incidents/INC-1/contact-access");
      assert.equal(calls[5].url, "/api/incidents/INC-1/correct");
      const corrBody = JSON.parse(calls[5].opts.body);
      assert.equal(corrBody.ai_category, "security");
      assert.equal(corrBody.urgency, "P2");
      assert.equal("category" in corrBody, false);
    } finally {
      if (origSec === undefined) delete globalThis.CommensysSecurity;
      else globalThis.CommensysSecurity = origSec;
    }
  });

  it("propagates real HTTP 409 / 403 details via ApiHttpError without hiding failures", async () => {
    const origFetch = globalThis.fetch;
    globalThis.fetch = async (url) => {
      if (url.includes("/offer")) {
        return {
          ok: false,
          status: 409,
          json: async () => ({
            detail: "Waiting for Laya triage analysis or manual admin correction (HITL active).",
          }),
        };
      }
      return {
        ok: false,
        status: 403,
        json: async () => ({ detail: "Admin privileges required." }),
      };
    };
    try {
      await assert.rejects(
        () => ApiBridge.offerIncident("INC-HITL", "ahmad-relawan"),
        (err) => err instanceof ApiBridge.ApiHttpError && err.status === 409 && err.message.includes("HITL"),
      );
      await assert.rejects(
        () => ApiBridge.fetchAuditLogs("INC-HITL"),
        (err) => err instanceof ApiBridge.ApiHttpError && err.status === 403,
      );
    } finally {
      globalThis.fetch = origFetch;
    }
  });

  it("normalizes coarse/Laya fields and merges full WS lifecycle delta chain", () => {
    const base = Mapper.normalizeIncidentFromApi({
      id: "INC-M1",
      title: "Sinyal Darurat SOS",
      description: "Butuh evakuasi asap tebal",
      category: "sos",
      urgency: "P1",
      approx_latitude: -6.362,
      approx_longitude: 106.824,
      location_precision: "coarse",
      triage_status: "pending",
      needs_review: true,
      cluster_id: "CLS-07",
      cluster_meta: { eps_meters: 150, window_minutes: 30, peer_ids: ["INC-M1", "INC-M2"] },
      laya_advice: { confidence: 0.72, rationale: "Triage awal", fallback_reason: null },
    });

    assert.equal(base.lat, -6.362);
    assert.equal(base.lng, 106.824);
    assert.equal(base.locationPrecision, "coarse");
    assert.equal(base.triageStatus, "pending");
    assert.equal(base.clusterId, "CLS-07");

    const aiUpdated = Mapper.mergeWsFrameIntoIncident(base, {
      type: "incident.ai_updated",
      id: "INC-M1",
      triage_status: "completed",
      ai_category: "fire",
      ai_confidence: 0.94,
      ai_provider: "laya_private",
      ai_model_version: "laya-0.5-private",
      laya_advice: { confidence: 0.94, rationale: "Kebakaran dikonfirmasi Laya." },
    });
    assert.equal(aiUpdated.triageStatus, "completed");
    assert.equal(aiUpdated.aiCategory, "fire");
    assert.equal(aiUpdated.aiProvider, "laya_private");
    assert.equal(aiUpdated.lat, -6.362);

    const corrected = Mapper.mergeWsFrameIntoIncident(aiUpdated, {
      type: "incident.corrected",
      id: "INC-M1",
      triage_status: "reviewed",
      needs_review: false,
      urgency: "P2",
      urgency_source: "coordinator_corrected",
    });
    assert.equal(corrected.triageStatus, "reviewed");
    assert.equal(corrected.needsReview, false);
    assert.equal(corrected.urgency, "P2");

    const split = Mapper.mergeWsFrameIntoIncident(corrected, {
      type: "incident.cluster_split",
      id: "INC-M1",
    });
    assert.equal(split.clusterId, null);
    assert.equal(split.clusterMeta, null);

    const offered = Mapper.mergeWsFrameIntoIncident(split, {
      type: "incident.offered",
      id: "INC-M1",
      offered_to: "ahmad-relawan",
    });
    assert.equal(offered.offeredTo, "ahmad-relawan");

    const accepted = Mapper.mergeWsFrameIntoIncident(offered, {
      type: "incident.assignment_accepted",
      id: "INC-M1",
      accepted_by: "ahmad-relawan",
      status: "accepted",
    });
    assert.equal(accepted.acceptedBy, "ahmad-relawan");
    assert.equal(accepted.status, "accepted");

    const resolved = Mapper.mergeWsFrameIntoIncident(accepted, {
      type: "incident.resolved",
      id: "INC-M1",
      status: "resolved",
      video_url: "/api/media/vid123",
      media_items: [
        { kind: "photo", url: "/api/media/pic123", file_name: "foto.png" },
        { kind: "video", url: "/api/media/vid123", file_name: "clip.mp4" },
      ],
    });
    assert.equal(resolved.status, "resolved");
    assert.equal(resolved.videoUrl, "/api/media/vid123");
    assert.equal(resolved.mediaItems.length, 2);

    globalThis.window = globalThis;
    require("../../../../web/src/cad/detail/cad_detail_sections.js");
    const html = globalThis.window.renderPhotoSection(resolved);
    assert.ok(html.includes('class="cad-media-thumb-btn is-video"'));
    assert.ok(html.includes('data-media-kind="video"'));
    assert.ok(html.includes("/api/media/vid123"));
    assert.ok(html.includes("Foto &amp; Video") || html.includes("Foto & Video"));
    assert.equal(html.includes("delete"), false);
  });
});
