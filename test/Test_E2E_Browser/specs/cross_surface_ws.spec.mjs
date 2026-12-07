// Spec 03: Cross-surface real-time WebSocket coherence (:8080 Reporter <-> :1880 Admin CAD via :8000).
import { expect, test } from "@playwright/test";
import { API_URL, ADMIN_CREDS, attachRuntimeGuards, loginAdminCadBrowser, loginFlutterReporter } from "../helpers/runtime_guards.mjs";

test("Spec 03: Live SOS pushed via Reporter surfaces on Admin CAD over WebSocket without reload and resolve syncs back", async ({ browser }) => {
  const repCtx = await browser.newContext();
  const admCtx = await browser.newContext();
  const repPage = await repCtx.newPage();
  const admPage = await admCtx.newPage();

  const repGuards = attachRuntimeGuards(repPage, { ignorePaths: ["tile.openstreetmap.org", "favicon.png", "favicon.ico"] });
  const admGuards = attachRuntimeGuards(admPage, { ignorePaths: ["tile.openstreetmap.org", "unpkg.com", "fonts.googleapis.com", "fonts.gstatic.com", "favicon.ico"] });

  try {
    await loginAdminCadBrowser(admPage);
    await loginFlutterReporter(repPage, { username: "e2e_sender", password: "E2eSender#2026" });
    const initialCount = Number((await admPage.locator("#cad-queue-count-value").innerText()).trim());

    // Logged-in reporter (without prior active SOS) triggers an authenticated POST /api/incidents.
    const liveTitle = `Live E2E Insiden ${Date.now()}`;
    const createRes = await repPage.evaluate(async ({ apiUrl, title }) => {
      const loginR = await fetch(`${apiUrl}/api/auth/login`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ username_or_email: "e2e_sender", password: "E2eSender#2026" }),
      });
      const loginBody = await loginR.json();
      const postR = await fetch(`${apiUrl}/api/incidents`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Authorization: `Bearer ${loginBody.access_token}`,
          "Idempotency-Key": `e2e-live-${Date.now()}`,
        },
        body: JSON.stringify({
          title,
          description: "Validasi sinkronisasi WebSocket lintas permukaan.",
          category: "fire",
          latitude: -6.364,
          longitude: 106.828,
          location_source: "gps",
          severity: "high",
        }),
      });
      return { status: postR.status, body: await postR.json() };
    }, { apiUrl: API_URL, title: liveTitle });

    expect(createRes.status).toBe(201);
    const createdId = createRes.body.id;

    // Both Reporter Web (:8080) and Admin CAD (:1880) receive the live ticket over WebSocket without reload.
    await expect(repPage.getByText(/See Ticket/i)).toBeVisible({ timeout: 15_000 });
    await expect(admPage.locator("#queue-list")).toContainText(createdId, { timeout: 15_000 });
    await expect.poll(async () => Number((await admPage.locator("#cad-queue-count-value").innerText()).trim()), { timeout: 10_000 }).toBeGreaterThan(initialCount);

    // Expanding the live ticket shows liveTitle in queue dropdown + description in detail panel; admin resolves cleanly.
    const ticketCard = admPage.locator(`#queue-list .ticket-card[data-id="${createdId}"]`);
    const statusEditBtn = ticketCard.locator(`.btn-toggle-edit-status[data-id="${createdId}"]`);
    if (!(await statusEditBtn.isVisible())) {
      await ticketCard.locator(`.ticket-toggle-header[data-toggle-id="${createdId}"]`).click();
    }
    await expect(ticketCard).toContainText(liveTitle, { timeout: 10_000 });
    await expect(admPage.locator("#cad-detail-column")).toContainText("Validasi sinkronisasi WebSocket lintas permukaan.", { timeout: 10_000 });
    await statusEditBtn.click();
    await admPage.selectOption(`#status-select-${createdId}`, "Finished");
    await admPage.fill(`#status-reason-${createdId}`, "E2E insiden ditangani lintas permukaan.");
    await Promise.all([
      admPage.waitForResponse((r) => r.url().includes(`/api/incidents/${createdId}/status`) && r.status() === 200, { timeout: 10_000 }),
      admPage.locator(`.btn-submit-edit-status[data-id="${createdId}"]`).click(),
    ]);
    await expect(ticketCard).toContainText("Finished", { timeout: 10_000 });

    repGuards.assertZeroErrors();
    admGuards.assertZeroErrors();
  } finally {
    await repCtx.close();
    await admCtx.close();
  }
});
