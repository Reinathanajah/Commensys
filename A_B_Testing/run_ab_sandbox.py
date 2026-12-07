"""Cross-platform A/B Testing launcher running 2 isolated Flutter Web + Widget instances against 1 API."""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time
import urllib.request
import webbrowser

_SANDBOX_DIR = Path(__file__).resolve().parent
_REPO_ROOT = _SANDBOX_DIR.parent
if str(_SANDBOX_DIR) not in sys.path:
    sys.path.insert(0, str(_SANDBOX_DIR))

from web_builder import ensure_web_bundle  # noqa: E402


def load_sandbox_config(config_path: Path | None = None) -> dict:
    return json.loads((config_path or (_SANDBOX_DIR / "sandbox_config.json")).read_text(encoding="utf-8"))


def build_instance_urls(config: dict) -> dict[str, dict[str, str]]:
    host = str(config.get("backend_host") or "127.0.0.1")
    api_base = f"http://{host}:{int(config.get('backend_port') or 8000)}"
    urls: dict[str, dict[str, str]] = {}
    for key, spec in (config.get("instances") or {}).items():
        port, tag = int(spec["port"]), str(spec["instance"])
        widget_route = str(spec.get("widget_route") or "/widget-home")
        query = f"?instance={tag}&api={api_base}&fresh=1"
        urls[key] = {
            "label": str(spec.get("label") or key),
            "app_url": f"http://{host}:{port}/{query}",
            "widget_url": f"http://{host}:{port}{widget_route}{query}",
            "suggested_email": str(spec.get("suggested_email") or ""),
        }
    return urls


def _is_healthy(url: str) -> bool:
    try:
        with urllib.request.urlopen(url, timeout=1.0) as resp:
            return int(resp.status) == 200
    except Exception:
        return False


def _wait_ready(url: str, *, timeout_s: float = 20.0) -> bool:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        if _is_healthy(url):
            return True
        time.sleep(0.4)
    return False


def _stop_all(procs: list[subprocess.Popen]) -> None:
    for p in reversed(procs):
        if p.poll() is None:
            try: p.terminate()
            except Exception: pass
    deadline = time.monotonic() + 4.0
    for p in reversed(procs):
        if p.poll() is None:
            try: p.wait(timeout=max(0.2, deadline - time.monotonic()))
            except Exception:
                try: p.kill()
                except Exception: pass


def _print_banner(urls: dict[str, dict[str, str]], api_health: str, cfg: dict) -> None:
    print("\n=== COMMENSYS A/B SANDBOX ACTIVE (FLUTTER WEB + WIDGET) ===")
    for item in urls.values():
        print(f"- {item['label']}\n  App   : {item['app_url']}\n  Widget: {item['widget_url']}")
        if item["suggested_email"]:
            print(f"  Login : {item['suggested_email']}")
    print(f"- Shared Backend Health: {api_health}\n- {cfg.get('admin_cli_note', '')}\nPress Ctrl+C to stop.\n")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Commensys A/B Testing Dual Flutter Web + Widget Sandbox.")
    parser.add_argument("--rebuild", action="store_true", help="Rebuild build/web before starting servers.")
    parser.add_argument("--seed-hendra", action="store_true", help="Run idempotent Hendra 5-participant injector first.")
    parser.add_argument("--no-backend", action="store_true", help="Reuse existing backend at :8000 instead of spawning uvicorn.")
    parser.add_argument("--open", action="store_true", help="Open User A and User B URLs in browser windows.")
    parser.add_argument("--check", action="store_true", help="Print resolved URLs & exit without starting servers.")
    args = parser.parse_args(argv)

    cfg = load_sandbox_config()
    urls = build_instance_urls(cfg)
    host, api_port = str(cfg.get("backend_host") or "127.0.0.1"), int(cfg.get("backend_port") or 8000)
    api_health = f"http://{host}:{api_port}/health"
    if args.check:
        print(json.dumps({"backend_health": api_health, "instances": urls, "scope": "flutter_web_and_widget_only"}, indent=2))
        return 0

    env = dict(os.environ)
    env.setdefault("COMMENCYS_BIND_HOST", host)
    pycache_dir = _REPO_ROOT / ".pycache" / "bytecode"
    pycache_dir.mkdir(parents=True, exist_ok=True)
    env["PYTHONPYCACHEPREFIX"] = str(pycache_dir)

    if args.seed_hendra:
        subprocess.run([sys.executable, "-B", "dummy/backend/scripts/seeds/inject_hendra_participants.py"], cwd=str(_REPO_ROOT), env=env, check=True)
    ensure_web_bundle(_REPO_ROOT, force_rebuild=args.rebuild)

    procs: list[subprocess.Popen] = []
    try:
        if not args.no_backend and not _is_healthy(api_health):
            procs.append(subprocess.Popen([sys.executable, "-B", "-m", "uvicorn", "backend.app.main:app", "--host", host, "--port", str(api_port)], cwd=str(_REPO_ROOT), env=env))
            _wait_ready(api_health, timeout_s=25.0)
        for spec in (cfg.get("instances") or {}).values():
            port = int(spec["port"])
            procs.append(subprocess.Popen([sys.executable, "-B", "backend/scripts/serve_flutter_8080.py", "--port", str(port)], cwd=str(_REPO_ROOT), env=env))
            _wait_ready(f"http://{host}:{port}/", timeout_s=10.0)
        _print_banner(urls, api_health, cfg)
        if args.open:
            for item in urls.values():
                webbrowser.open_new(item["app_url"])
        while all(p.poll() is None for p in procs):
            time.sleep(0.6)
    except KeyboardInterrupt:
        pass
    finally:
        _stop_all(procs)
    return 0


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    raise SystemExit(main())
