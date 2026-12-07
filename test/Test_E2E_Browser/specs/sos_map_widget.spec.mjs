// Spec 01: Auth login, Page SOS See Ticket count, TickerMode Map polling isolation, & /widget-home.
import { expect, test } from "@playwright/test";
import { attachRuntimeGuards, enableFlutterSemantics, flutterEntryUrl, loginFlutterReporter } from "../helpers/runtime_guards.mjs";

test("Spec 01: Reporter login converges to See Ticket > 0, Map banner shows cleanly, & TickerMode halts participant leaks", async ({ page }) => {
  const guards = attachRuntimeGuards(page, { ignorePaths: ["tile.openstreetmap.org", "favicon.png"] });

  await loginFlutterReporter(page);

  await expect(page.getByText(/See Ticket/i)).toBeVisible({ timeout: 20_000 });
  await expect(page.getByText(/Coba lagi/i)).toHaveCount(0);

  // Confirm See Ticket displays > 0 seeded tickets (never "See Ticket 0").
  const sosText = await page.locator("flt-semantics-host").innerText();
  expect(sosText).toMatch(/See Ticket[\s\S]*[1-9]\d*/i);

  // Confirm no Map participant polling leaked while still on the SOS tab.
  const leakedOnSos = guards.apiRequests.filter((r) => /\/api\/incidents\/[^/]+\/participants/.test(r.url));
  expect(leakedOnSos).toHaveLength(0);

  // Switch to Map tab ("Peta") -> geolocation blocked banner renders above map without blocking modal.
  await page.getByRole("button", { name: /^Peta(?:\s|$)/i }).click();
  await expect(page.locator('[aria-label*="Aktifkan izin lokasi" i]').first()).toBeVisible({ timeout: 15_000 });
  const mapGroupLabel = (await page.locator('[aria-label*="Events Nearby" i]').first().getAttribute("aria-label")) || "";
  expect(mapGroupLabel).toMatch(/There are\s+[1-9]\d*\s+Events Nearby/i);

  // Return to SOS tab ("SOS") and confirm /participants polling halts completely via TickerMode.
  await page.getByRole("button", { name: /^SOS(?:\s|$)/i }).click();
  await expect(page.getByText(/See Ticket[\s\S]*[1-9]\d*/i)).toBeVisible({ timeout: 10_000 });
  const returnedAt = Date.now();
  await page.waitForTimeout(2600);
  const leakedAfterLeave = guards.apiRequests.filter(
    (r) => r.ts > returnedAt + 400 && /\/api\/incidents\/[^/]+\/participants/.test(r.url),
  );
  expect(leakedAfterLeave).toHaveLength(0);

  // Verify /widget-home surface boots cleanly without console errors or 404s.
  await page.goto(flutterEntryUrl("/widget-home", { instance: "w1" }), { waitUntil: "domcontentloaded" });
  await enableFlutterSemantics(page);
  guards.assertZeroErrors();
});
