import { describe, it } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

import Mapper from "../../../web/src/cad/triage/cad_incident_mapper.js";
import CadWsRouter from "../../../web/src/cad/socket/cad_ws_router.js";
import { createFakeBus } from "../../Test_Admin/web/helpers/mock_cad_env.mjs";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const sanitize = require(path.resolve("web/src/core/sanitize.js"));

function loadWebScripts(relPaths, extraGlobals = {}) {
  const ctx = {
    console, Math, Number, String, Array, Map, Set, Date, JSON,
    escapeHtml: sanitize.escapeHtml,
    sanitizeUrl: sanitize.sanitizeUrl,
    iconSvg: () => "<svg></svg>",
    getPriorityCircleColor: () => "#ef4444",
    getLevelLabel: (u) => u || "P1",
    formatTicketId: (id) => id,
    formatStatusMeta: (s) => ({ label: s, class: "" }),
    ...extraGlobals,
  };
  ctx.window = ctx;
  ctx.globalThis = ctx;
  vm.createContext(ctx);
  for (const rel of relPaths) {
    vm.runInContext(fs.readFileSync(path.resolve(rel), "utf8"), ctx, { filename: rel });
  }
  return ctx;
}

describe("Non-blocking Laya realtime loading buffer & live delivery (Admin Web)", () => {
  it("Admin CAD queue cards & detail panel show loading buffer when pending and update live on incident.ai_updated", () => {
    const bus = createFakeBus([
      Mapper.normalizeIncidentFromApi({
        id: "INC-CAD-RT-1",
        title: "Laporan darurat lift macet",
        category: "facility",
        urgency: "P2",
        triage_status: "pending",
      }),
    ]);
    const ctx = loadWebScripts(["web/src/cad/cad_cards.js", "web/src/cad/detail/cad_detail_sections.js"]);

    const pendingCard = ctx.renderTicketCard(bus.getIncident("INC-CAD-RT-1"), true, false, false, false, false, bus.getIncidents());
    assert.ok(pendingCard.includes('data-card-laya-state="pending"'));
    assert.ok(pendingCard.includes("animate-spin"));

    const pendingDetail = ctx.renderModelScoreSection(bus.getIncident("INC-CAD-RT-1"));
    assert.ok(pendingDetail.includes('data-detail-laya-state="pending"'));
    assert.ok(pendingDetail.includes('data-laya-loading-buffer="true"'));

    let adminRenders = 0;
    let hydrations = 0;
    CadWsRouter.routeWsMessage(
      {
        type: "incident.ai_updated",
        id: "INC-CAD-RT-1",
        triage_status: "completed",
        ai_confidence: 0.88,
        ai_rationale: "Prioritaskan teknisi gedung & tim medis cadangan.",
        ai_model_version: "laya-0.5-remote",
        voice_transcript: "Ada bau <gas> di koridor 3",
        media_context_summary: "Audio: Ada bau gas",
        laya_advice: { routing_model: "gemma-4-31b-it", truncated: true, rationale: "Prioritaskan teknisi gedung & tim medis cadangan." },
      },
      { bus, mapper: Mapper, scheduleHydrate: () => { hydrations += 1; }, renderFn: () => { adminRenders += 1; } },
    );

    assert.equal(adminRenders, 1);
    assert.equal(hydrations, 1);
    const updated = bus.getIncident("INC-CAD-RT-1");
    const readyCard = ctx.renderTicketCard(updated, true, false, false, false, false, bus.getIncidents());
    assert.ok(!readyCard.includes('data-card-laya-state="pending"'));
    const readyDetail = ctx.renderModelScoreSection(updated);
    assert.ok(!readyDetail.includes('data-laya-loading-buffer="true"'));
    assert.ok(readyDetail.includes(">88<"));
    assert.ok(readyDetail.includes("gemma-4-31b-it"));
    assert.ok(readyDetail.includes("Truncated"));
    assert.ok(readyDetail.includes("Prioritaskan teknisi gedung &amp; tim medis cadangan."));
    const narrativeHtml = ctx.renderNarrativeSection(updated);
    assert.ok(narrativeHtml.includes('data-voice-transcript="true"'));
    assert.ok(narrativeHtml.includes("&lt;gas&gt;"));
  });
});
