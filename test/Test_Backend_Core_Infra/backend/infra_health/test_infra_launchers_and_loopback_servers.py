from __future__ import annotations

from http.server import ThreadingHTTPServer
import importlib.util
from pathlib import Path
import threading

import httpx

ROOT = Path(__file__).resolve().parents[4]


def _load_script(rel_path: str, name: str):
    spec = importlib.util.spec_from_file_location(name, ROOT / rel_path)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_loopback_8080_http_server_serves_headers_and_entries(tmp_path: Path) -> None:
    mod_8080 = _load_script("backend/scripts/serve_flutter_8080.py", "serve_flutter_8080")
    assert not (ROOT / "backend/scripts/serve_volunteer_8081.py").exists()

    # 1. Start Flutter 8080 handler pointing at temporary build/web artifact -> verifies COOP/COEP
    fake_build = tmp_path / "web_out"
    fake_build.mkdir(parents=True, exist_ok=True)
    (fake_build / "index.html").write_text("<html><body>Flutter Reporter OK</body></html>", encoding="utf-8")
    orig_dir = mod_8080.DIRECTORY
    mod_8080.DIRECTORY = fake_build
    srv_8080 = ThreadingHTTPServer(("127.0.0.1", 0), mod_8080.FlutterHandler)
    threading.Thread(target=srv_8080.serve_forever, daemon=True).start()
    try:
        resp = httpx.get(f"http://127.0.0.1:{srv_8080.server_address[1]}/index.html", timeout=2.0)
        assert resp.status_code == 200
        assert "Flutter Reporter OK" in resp.text
        assert resp.headers.get("cross-origin-opener-policy") == "same-origin"
        assert resp.headers.get("cross-origin-embedder-policy") == "credentialless"
    finally:
        srv_8080.shutdown()
        srv_8080.server_close()

    dyn_build = tmp_path / "web_out_dyn"
    dyn_build.mkdir(parents=True, exist_ok=True)
    (dyn_build / ".last_build_id").write_text("build-v1", encoding="utf-8")
    (dyn_build / "main.dart.js").write_text("console.log('v1');", encoding="utf-8")
    mod_8080.DIRECTORY = dyn_build
    srv_dyn = ThreadingHTTPServer(("127.0.0.1", 0), mod_8080.FlutterHandler)
    threading.Thread(target=srv_dyn.serve_forever, daemon=True).start()
    try:
        stamp_v1 = mod_8080.resolve_build_stamp(dyn_build)
        dyn = httpx.get(f"http://127.0.0.1:{srv_dyn.server_address[1]}/", timeout=2.0)
        assert dyn.status_code == 200
        assert "flutter_bootstrap.js" in dyn.text and "#ffffff" in dyn.text
        assert stamp_v1 in dyn.text and dyn.headers.get("cache-control") == "no-store"

        dyn_auth = httpx.get(f"http://127.0.0.1:{srv_dyn.server_address[1]}/auth", timeout=2.0)
        assert dyn_auth.status_code == 200 and "force=true" in dyn_auth.text

        js_resp = httpx.get(f"http://127.0.0.1:{srv_dyn.server_address[1]}/main.dart.js", timeout=2.0)
        assert js_resp.status_code == 200 and js_resp.headers.get("cache-control") == "no-cache"

        (dyn_build / ".last_build_id").write_text("build-v2", encoding="utf-8")
        (dyn_build / "main.dart.js").write_text("console.log('v2-rebuild');", encoding="utf-8")
        stamp_v2 = mod_8080.resolve_build_stamp(dyn_build)
        assert stamp_v2 != stamp_v1
        dyn_v2 = httpx.get(f"http://127.0.0.1:{srv_dyn.server_address[1]}/", timeout=2.0)
        assert stamp_v2 in dyn_v2.text
    finally:
        srv_dyn.shutdown()
        srv_dyn.server_close()
        mod_8080.DIRECTORY = orig_dir


def test_compose_keycloak_proxy_and_cross_platform_launchers_invariants() -> None:
    compose_txt = (ROOT / "compose.yaml").read_text(encoding="utf-8")
    assert "healthcheck:" in compose_txt
    assert "keycloak" not in compose_txt.lower() and "mailpit" not in compose_txt.lower()
    assert "apply_migrations.py" in compose_txt and "migrate:" in compose_txt
    assert "Dockerfile" in compose_txt and "D:/" not in compose_txt
    assert "OSRM_MOTORCYCLE_URL" in compose_txt and "OSRM_FOOT_URL" in compose_txt
    for profile in ("data", "routing", "api"):
        assert profile in compose_txt

    caddy = (ROOT / "config/caddy/Caddyfile").read_text(encoding="utf-8")
    nginx = (ROOT / "config/nginx/commensys.conf").read_text(encoding="utf-8")
    for hdr in ("X-JIT-Token", "X-Client-Fingerprint", "X-CSRF-Token"):
        assert hdr in caddy
    assert "location /ws/" in nginx and "proxy_set_header Upgrade" in nginx

    bat = (ROOT / "start_all_three_ports.bat").read_text(encoding="utf-8")
    sh_bytes = (ROOT / "start_all_three_ports.sh").read_bytes()
    sh_txt = sh_bytes.decode("utf-8")
    assert b"\r\n" not in sh_bytes, "start_all_three_ports.sh must use LF endings for macOS/POSIX"
    for port in ("8000", "8080"):
        assert port in bat and port in sh_txt
    assert "serve_volunteer_8081" not in bat and "serve_volunteer_8081" not in sh_txt
    assert "8081" not in bat and "8081" not in sh_txt
    assert "commencys_admin_cli.mjs" in bat and "commencys_admin_cli.mjs" in sh_txt
