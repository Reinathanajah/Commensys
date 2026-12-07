// Spec 04: Lighthouse TBT / CLS / Accessibility / Best-Practices budgets on :8080 & :1880.
import fs from "node:fs";
import net from "node:net";
import { chromium, expect, test } from "@playwright/test";
import lighthouse from "lighthouse";
import { ADMIN_URL, FLUTTER_URL, attachRuntimeGuards } from "../helpers/runtime_guards.mjs";

function getFreePort() {
  return new Promise((resolve, reject) => {
    const srv = net.createServer();
    srv.listen(0, "127.0.0.1", () => {
      const { port } = srv.address();
      srv.close((err) => (err ? reject(err) : resolve(port)));
    });
  });
}

async function runLighthouseAudit(cdpPort, targetUrl) {
  const runnerResult = await lighthouse(targetUrl, {
    port: cdpPort,
    output: "json",
    logLevel: "error",
    onlyCategories: ["performance", "accessibility", "best-practices"],
    formFactor: "desktop",
    screenEmulation: { mobile: false, width: 1366, height: 820, deviceScaleFactor: 1, disabled: false },
  });
  const lhr = runnerResult?.lhr;
  if (!lhr) throw new Error(`Lighthouse returned empty LHR for ${targetUrl}`);
  return {
    tbtMs: Number(lhr.audits?.["total-blocking-time"]?.numericValue ?? 0),
    cls: Number(lhr.audits?.["cumulative-layout-shift"]?.numericValue ?? 0),
    accessibility: Math.round((lhr.categories?.accessibility?.score ?? 0) * 100),
    bestPractices: Math.round((lhr.categories?.["best-practices"]?.score ?? 0) * 100),
    clsElements: (lhr.audits?.["layout-shift-elements"]?.details?.items || []).map((i) => `${i.node?.snippet || i.node?.selector}: ${i.score}`),
    longTasks: (lhr.audits?.["long-tasks"]?.details?.items || []).slice(0, 6).map((t) => `${Math.round(t.duration)}ms@${Math.round(t.startTime)}ms`),
    errorsInConsole: Number(lhr.audits?.["errors-in-console"]?.score ?? 1),
    inspectorIssues: Number(lhr.audits?.["inspector-issues"]?.score ?? 1),
  };
}

test("Spec 04: Chromium Lighthouse budgets & global zero console-error / 5xx gates pass on :8080 and :1880", async () => {
  const cdpPort = await getFreePort();
  const chromeFallback = ["C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe", "/usr/bin/chromium", "/usr/bin/google-chrome"].find((p) => fs.existsSync(p));
  const useFallback = !fs.existsSync(chromium.executablePath()) && Boolean(chromeFallback);
  const browser = await chromium.launch({
    headless: true,
    ...(useFallback ? { executablePath: chromeFallback } : {}),
    args: [`--remote-debugging-port=${cdpPort}`, "--no-sandbox"],
  });

  try {
    const context = await browser.newContext();
    const page = await context.newPage();
    const guards = attachRuntimeGuards(page, { ignorePaths: ["tile.openstreetmap.org", "unpkg.com", "fonts.googleapis.com", "fonts.gstatic.com", "favicon.png", "favicon.ico"] });

    // 1. Audit Admin CAD (:1880) — close warm-up tab to about:blank so Lighthouse audits a single renderer thread
    await page.goto(ADMIN_URL, { waitUntil: "domcontentloaded" });
    await page.locator("#cad-queue-count-value").waitFor({ state: "visible", timeout: 15_000 });
    guards.assertZeroErrors();
    await page.goto("about:blank");
    const admMetrics = await runLighthouseAudit(cdpPort, ADMIN_URL);
    console.log("Lighthouse :1880 metrics:", JSON.stringify(admMetrics));
    const admTbtBudgetMs = process.env.CI ? 600 : 250;
    expect(admMetrics.tbtMs).toBeLessThan(admTbtBudgetMs);
    expect(admMetrics.cls, `CLS elements: ${admMetrics.clsElements.join("; ")}`).toBeLessThan(0.1);
    expect(admMetrics.accessibility).toBeGreaterThanOrEqual(90);
    expect(admMetrics.bestPractices).toBeGreaterThanOrEqual(90);

    // 2. Audit Flutter Web Wasm -O4 (.br/.gz) (:8080)
    const wMetrics = await runLighthouseAudit(cdpPort, `${FLUTTER_URL}/?fresh=1`);
    console.log("Lighthouse :8080 metrics:", JSON.stringify(wMetrics));
    expect(wMetrics.cls).toBeLessThan(0.1);
    expect(wMetrics.tbtMs).toBeLessThan(600);
    expect(wMetrics.accessibility).toBeGreaterThanOrEqual(90);
    expect(wMetrics.errorsInConsole).toBe(1);
    expect(wMetrics.inspectorIssues).toBe(1);
    expect(wMetrics.bestPractices).toBeGreaterThanOrEqual(80);
    guards.assertZeroErrors();
  } finally {
    await browser.close();
  }
});
