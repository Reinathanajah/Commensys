// Shared Playwright runtime console/5xx/404 guards, URL builders, and Flutter Web helpers.
import { expect } from "@playwright/test";

export const API_URL = `http://127.0.0.1:${process.env.E2E_API_PORT || "18100"}`;
export const FLUTTER_URL = `http://127.0.0.1:${process.env.E2E_FLUTTER_PORT || "18180"}`;
export const ADMIN_URL = `http://127.0.0.1:${process.env.E2E_ADMIN_PORT || "18880"}`;

export const REPORTER_CREDS = {
  username: process.env.SEED_REPORTER_USERNAME || "wahibjosh",
  password: process.env.SEED_REPORTER_PASSWORD || "joshwahib",
};

export const ADMIN_CREDS = {
  username: process.env.SEED_ADMIN_DISPLAY_NAME || "The-Chosen-One",
  password: process.env.SEED_ADMIN_PASSWORD || "J0sh_j*l3K_G4nt3ng",
};

export function flutterEntryUrl(routePath = "/", extraParams = {}) {
  const qs = new URLSearchParams({ fresh: "1", api: API_URL, instance: "e2e", ...extraParams });
  return `${FLUTTER_URL}${routePath}?${qs.toString()}`;
}

export function attachRuntimeGuards(page, { ignorePaths = [], allowedErrorStatuses = [] } = {}) {
  const errors = [];
  const apiRequests = [];
  const ignoredHttpFailureUrls = [];

  page.on("pageerror", (err) => errors.push(`pageerror: ${err?.message || err}`));
  page.on("console", (msg) => {
    if (msg.type() === "error") {
      const txt = msg.text();
      const locUrl = msg.location?.()?.url || "";
      if (ignorePaths.some((p) => txt.includes(p) || locUrl.includes(p))) return;
      if (/Failed to load resource/i.test(txt) && ignoredHttpFailureUrls.length > 0) return;
      errors.push(`console.error: ${txt}${locUrl ? ` (${locUrl})` : ""}`);
    }
  });
  page.on("request", (req) => {
    apiRequests.push({ url: req.url(), method: req.method(), ts: Date.now() });
  });
  page.on("response", (res) => {
    const status = res.status();
    const url = res.url();
    if (ignorePaths.some((p) => url.includes(p))) {
      if (status >= 400) ignoredHttpFailureUrls.push(`${status}:${url}`);
      return;
    }
    if (allowedErrorStatuses.includes(status)) return;
    if (status >= 500 || status === 404) {
      errors.push(`HTTP ${status} on ${url}`);
    }
  });

  return {
    apiRequests,
    assertZeroErrors: () => expect(errors, `Unexpected browser/network errors:\n${errors.join("\n")}`).toEqual([]),
  };
}

export async function enableFlutterSemantics(page) {
  await page.locator("flt-semantics, flt-semantics-placeholder").first().waitFor({ state: "attached", timeout: 25_000 });
  if ((await page.locator("flt-semantics").count()) === 0) {
    await page.locator("flt-semantics-placeholder").first().dispatchEvent("click");
    await page.locator("flt-semantics").first().waitFor({ state: "attached", timeout: 15_000 });
  }
}

export async function loginFlutterReporter(page, creds = REPORTER_CREDS) {
  await page.goto(flutterEntryUrl("/"), { waitUntil: "domcontentloaded" });
  await enableFlutterSemantics(page);
  const loginBtn = page.getByRole("button", { name: /^Login$/i });
  await loginBtn.waitFor({ state: "visible", timeout: 15_000 });
  await loginBtn.click();

  const userBox = page.getByRole("textbox", { name: /^Username$/i });
  const passBox = page.getByRole("textbox", { name: /^Password$/i });
  await userBox.waitFor({ state: "visible", timeout: 10_000 });
  await userBox.click();
  await userBox.fill(creds.username);
  await expect(userBox).toHaveValue(creds.username, { timeout: 5_000 });
  await passBox.click();
  await passBox.fill(creds.password);
  await expect(passBox).toHaveValue(creds.password, { timeout: 5_000 });

  const [loginRes] = await Promise.all([
    page.waitForResponse((r) => r.url().includes("/api/auth/login") && r.request().method() === "POST", { timeout: 15_000 }),
    page.getByRole("button", { name: /^Sign in$/i }).click(),
  ]);
  const loginBody = loginRes.status() === 200 ? "" : await loginRes.text().catch(() => "");
  expect(loginRes.status(), `Login failed for ${creds.username}: ${loginBody}`).toBe(200);
}

export async function loginAdminCadBrowser(page) {
  await page.goto(ADMIN_URL, { waitUntil: "domcontentloaded" });
  await page.locator("#cad-queue-count-value").waitFor({ state: "visible", timeout: 15_000 });
  const form = page.locator("#admin-security-login-form");
  if (await form.isVisible()) {
    await page.fill("#input-admin-username", ADMIN_CREDS.username);
    await page.fill("#input-admin-password", ADMIN_CREDS.password);
    await Promise.all([
      page.waitForResponse((r) => r.url().includes("/api/auth/login") && r.status() === 200, { timeout: 10_000 }),
      form.locator('button[type="submit"]').click(),
    ]);
    await page.locator("#btn-admin-logout").waitFor({ state: "visible", timeout: 10_000 });
  }
}
