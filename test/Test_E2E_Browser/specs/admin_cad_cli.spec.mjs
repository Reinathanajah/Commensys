// Spec 02: Admin CAD Loopback CLI (:1880 proxy), spatial region filter, & HITL moderation.
import { expect, test } from "@playwright/test";
import { ADMIN_CREDS, attachRuntimeGuards, loginAdminCadBrowser } from "../helpers/runtime_guards.mjs";

test("Spec 02: Admin CAD CLI loads proxy tickets, triggers spatial/Auto-Locate filters, and persists HITL resolve", async ({ context, page }) => {
  await context.grantPermissions(["geolocation"]);
  await context.setGeolocation({ latitude: -6.364, longitude: 106.828 });
  const guards = attachRuntimeGuards(page, { ignorePaths: ["tile.openstreetmap.org", "unpkg.com", "fonts.googleapis.com", "fonts.gstatic.com", "favicon.ico"] });

  await loginAdminCadBrowser(page);
  await expect.poll(async () => Number((await page.locator("#cad-queue-count-value").innerText()).trim()), { timeout: 12_000 }).toBeGreaterThanOrEqual(2);

  // Test cascading Wilayah region selection & mandatory Jarak Terluar red dot marker on District select.
  const kotaSelect = page.locator("#select-filter-kota");
  await expect(kotaSelect).toBeVisible();
  await kotaSelect.waitFor({ state: "visible" });
  await expect.poll(async () => kotaSelect.locator("option").count(), { timeout: 10_000 }).toBeGreaterThan(2);

  // Choose any non-empty city option to verify cascading district dropdown hydration + spatial API query.
  const cityVal = await kotaSelect.locator("option").nth(1).getAttribute("value");
  if (cityVal) {
    await Promise.all([
      page.waitForResponse((r) => r.url().includes("/api/geo/wilayah/districts/") && r.status() === 200, { timeout: 10_000 }),
      kotaSelect.selectOption(cityVal),
    ]);
  }
  const kecSelect = page.locator("#select-filter-kecamatan");
  await expect.poll(async () => kecSelect.locator("option").count(), { timeout: 10_000 }).toBeGreaterThan(1);
  const distVal = await kecSelect.locator("option").nth(1).getAttribute("value");
  if (distVal) {
    await Promise.all([
      page.waitForResponse((r) => r.url().includes("/api/geo/wilayah/villages/") && r.status() === 200, { timeout: 10_000 }),
      kecSelect.selectOption(distVal),
    ]);
    const outerSelect = page.locator("#select-filter-jarak-terluar");
    await expect(outerSelect).toBeVisible({ timeout: 10_000 });
    await Promise.all([
      page.waitForResponse((r) => r.url().includes("/api/incidents") && r.status() === 200, { timeout: 10_000 }),
      outerSelect.selectOption("5000"),
    ]);
    await Promise.all([
      page.waitForResponse((r) => r.url().includes("/api/incidents") && r.status() === 200, { timeout: 10_000 }),
      page.locator("#select-filter-provinsi").selectOption(""),
    ]);
  }

  // Test Auto-Locate toggle round-trip without JS/proxy failures.
  const btnAuto = page.locator("#btn-auto-locate");
  await Promise.all([
    page.waitForResponse((r) => r.url().includes("/api/geo/auto-locate") && r.status() === 200, { timeout: 10_000 }),
    btnAuto.click(),
  ]);
  await expect(btnAuto).toHaveAttribute("aria-checked", "true");
  await Promise.all([
    page.waitForResponse((r) => r.url().includes("/api/incidents") && r.status() === 200, { timeout: 10_000 }),
    btnAuto.click(),
  ]);

  // Exercise HITL inline Level/Triage override form via hardware-attested Admin proxy (:1880).
  const firstToggle = page.locator("#queue-list .ticket-toggle-header").first();
  const targetId = await firstToggle.getAttribute("data-toggle-id");
  const editLevelBtn = page.locator(`.btn-toggle-edit-level[data-id="${targetId}"]`);
  if (!(await editLevelBtn.isVisible())) await firstToggle.click();
  await editLevelBtn.click();
  await page.selectOption(`#lvl-select-${targetId}`, "Emergency");
  await page.fill(`#lvl-reason-${targetId}`, "E2E verifikasi triase admin CAD");
  await Promise.all([
    page.waitForResponse((r) => r.url().includes(`/api/incidents/${targetId}/correct`) && r.status() === 200, { timeout: 10_000 }),
    page.locator(`.btn-submit-edit-level[data-id="${targetId}"]`).click(),
  ]);

  // Verify audit log date filter + hardware-attested Admin proxy (/api/audit/query) succeed cleanly.
  await page.selectOption("#select-audit-year", "2026");
  await expect(page.locator("#cad-detail-column")).not.toContainText("Specify the time", { timeout: 10_000 });
  const auditProbe = await page.evaluate(async () => {
    const r = await fetch("/api/audit/query?limit=10");
    return { status: r.status, body: await r.json() };
  });
  expect(auditProbe.status).toBe(200);
  expect(Array.isArray(auditProbe.body?.items)).toBe(true);
  guards.assertZeroErrors();
});
