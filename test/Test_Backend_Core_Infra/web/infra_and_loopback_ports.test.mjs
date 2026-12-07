import { describe, it } from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";

import { startLoopbackAdminServer } from "../../../tools/admin_cli/loopback_server.mjs";

describe("Integrate_06 Infra & Loopback Admin CLI Server", () => {
  it("refuses non-loopback binding unless explicitly permitted and serves dynamic DOM entry + backend proxy", async () => {
    assert.throws(
      () =>
        startLoopbackAdminServer({
          host: "0.0.0.0",
          port: 0,
          backendUrl: "http://127.0.0.1:8000",
          webDir: path.resolve("web"),
        }),
      /Refusing non-loopback host/,
    );

    const mockBackend = http.createServer((req, res) => {
      if (req.url === "/health" || req.url === "/api/health/dependencies") {
        res.statusCode = 200;
        res.setHeader("Content-Type", "application/json");
        res.end(
          JSON.stringify({
            status: "ok",
            service: "commencys-mvp",
            degraded: false,
            proxied_jit: req.headers["x-jit-token"] || null,
          }),
        );
        return;
      }
      res.statusCode = 404;
      res.end();
    });

    await new Promise((resolve) => mockBackend.listen(0, "127.0.0.1", resolve));
    const backendPort = mockBackend.address().port;
    const tempWebDir = fs.mkdtempSync(path.join(os.tmpdir(), "commencys-admin-06-"));
    fs.writeFileSync(path.join(tempWebDir, "styles.css"), ".workspace{display:flex}", "utf-8");

    let adminServer = null;
    try {
      // Dynamic HTML synthesis path (no cad.html on disk) + real reverse proxy to backend
      adminServer = await startLoopbackAdminServer({
        host: "127.0.0.1",
        port: 0,
        backendUrl: `http://127.0.0.1:${backendPort}`,
        webDir: tempWebDir,
      });
      const adminPort = adminServer.address().port;

      const rootResp = await fetch(`http://127.0.0.1:${adminPort}/`);
      assert.equal(rootResp.status, 200);
      assert.equal(rootResp.headers.get("x-content-type-options"), "nosniff");
      assert.equal(rootResp.headers.get("x-frame-options"), "DENY");
      const html = await rootResp.text();
      assert.ok(html.includes('id="view-admin"'));
      assert.ok(html.includes("/src/cad/cad_shell.js"));

      const legacyCadResp = await fetch(`http://127.0.0.1:${adminPort}/cad.html`);
      assert.equal(legacyCadResp.status, 404);

      const healthResp = await fetch(`http://127.0.0.1:${adminPort}/api/health/dependencies`, {
        headers: { "X-JIT-Token": "jit-demo-06" },
      });
      assert.equal(healthResp.status, 200);
      const body = await healthResp.json();
      assert.equal(body.status, "ok");
      assert.equal(body.proxied_jit, "jit-demo-06");

      const traversal = await fetch(`http://127.0.0.1:${adminPort}/../../package.json`);
      assert.equal(traversal.status, 404);
    } finally {
      if (adminServer) await new Promise((resolve) => adminServer.close(resolve));
      await new Promise((resolve) => mockBackend.close(resolve));
      fs.rmSync(tempWebDir, { recursive: true, force: true });
    }
  });

  it("verifies cross-platform port isolation in runtime config and compose.yaml without .env.example", () => {
    assert.equal(fs.existsSync(path.resolve(".env.example")), false);
    const configPy = fs.readFileSync(path.resolve("backend/app/config.py"), "utf-8");
    const adminCli = fs.readFileSync(path.resolve("tools/commencys_admin_cli.mjs"), "utf-8");
    const composeYaml = fs.readFileSync(path.resolve("compose.yaml"), "utf-8");
    assert.ok(configPy.includes('state_backend: str = "sqlite"'));
    assert.ok(configPy.includes("http://127.0.0.1:8000"));
    assert.ok(adminCli.includes("http://127.0.0.1:8000"));
    assert.ok(composeYaml.includes("127.0.0.1:8000:8000") && composeYaml.includes("apply_migrations.py") && !composeYaml.includes("keycloak"));
  });
});
