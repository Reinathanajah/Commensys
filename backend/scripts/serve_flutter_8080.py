import argparse
import gzip
import hashlib
import http.server
import os
import re
import secrets
from pathlib import Path

PORT = int(os.environ.get("COMMENCYS_FLUTTER_PORT", "8080") or "8080")
DIRECTORY = Path(__file__).resolve().parents[2] / "build" / "web"
_SERVER_BOOT_TOKEN = secrets.token_hex(6)
_LOOPBACK_ORIGIN_RE = re.compile(r"^https?://(127\.0\.0\.1|localhost|\[::1\])(:\d+)?$")
_APP_ROUTES = {
    "/",
    "/sos",
    "/map",
    "/alerts",
    "/search-users",
    "/settings",
    "/auth",
    "/app",
    "/reporter",
    "/volunteer",
    "/survey",
    "/widget-home",
    "/phone-dummy",
}
_COMPRESS_EXTS = {".html", ".js", ".mjs", ".wasm", ".json", ".css", ".svg", ".ttf", ".otf", ".frag"}
_GZ_CACHE: dict[tuple[str, int, int], bytes] = {}


def _gzip_bytes(raw: bytes) -> bytes:
    return gzip.compress(raw, compresslevel=6)


def resolve_build_stamp(directory: Path) -> str:
    """Computes a web session generation stamp invalidated on rebuilds or server restarts."""
    last_build = directory / ".last_build_id"
    main_js = directory / "main.dart.wasm" if (directory / "main.dart.wasm").is_file() else (directory / "main.dart.js")
    build_id = last_build.read_text(encoding="utf-8", errors="ignore").strip() if last_build.is_file() else ""
    main_stat = main_js.stat() if main_js.is_file() else None
    sig = f"{_SERVER_BOOT_TOKEN}:{build_id}:{main_stat.st_mtime_ns if main_stat else 0}:{main_stat.st_size if main_stat else 0}"
    return hashlib.sha256(sig.encode("utf-8")).hexdigest()[:16]


def _preload_tags(directory: Path) -> str:
    if not (directory / "main.dart.wasm").is_file():
        return ""
    return (
        '<link rel="modulepreload" href="main.dart.mjs">'
        '<link rel="preload" as="fetch" crossorigin href="main.dart.wasm">'
        '<link rel="preload" as="fetch" crossorigin href="canvaskit/skwasm.wasm">'
        '<link rel="preload" as="fetch" crossorigin href="assets/fonts/fallback/Roboto-Regular.ttf">'
    )


def build_dynamic_shell(directory: Path, route_path: str, *, default_route: str = "/") -> bytes:
    """Synthesizes a white #ffffff entry shell with per-build and per-instance web session hygiene."""
    stamp, force_intro = resolve_build_stamp(directory), ("true" if route_path == "/auth" else "false")
    rewrite_home = ""
    if default_route != "/" and route_path == "/":
        rewrite_home = f"history.replaceState(null,'','{default_route}'+location.search+location.hash);"
    page_title = "Commensys · Mobile HomeScreen & Bilah Notifikasi" if default_route == "/phone-dummy" else "Commensys"
    script = (
        f"(function(){{{rewrite_home}var stamp='{stamp}',force={force_intro};"
        "try{var q=new URLSearchParams(location.search);var inst=(q.get('instance')||'').replace(/[^a-zA-Z0-9_-]/g,'');var sfx=inst?'.'+inst:'';var k='commencys.web.build_stamp'+sfx;"
        "function scrub(st){try{for(var i=st.length-1;i>=0;i--){var n=st.key(i)||'';if(n.indexOf('commencys.auth')>=0&&(!inst||n.indexOf(sfx)>=0))st.removeItem(n);}}catch(_){}}"
        "if(force||q.has('intro')||q.has('fresh')||q.has('logout')){scrub(sessionStorage);scrub(localStorage);}"
        "sessionStorage.setItem(k,stamp);localStorage.setItem(k,stamp);"
        "if(q.has('fresh')||q.has('logout')){q.delete('fresh');q.delete('logout');var qs=q.toString();history.replaceState(null,'',location.pathname+(qs?'?'+qs:'')+location.hash);}"
        "}catch(_){}"
        "var cleanup=function(){if('serviceWorker'in navigator)navigator.serviceWorker.getRegistrations().then(function(rs){rs.forEach(function(r){r.unregister();});});"
        "if('caches'in window)caches.keys().then(function(ks){ks.forEach(function(c){if(c.indexOf('flutter')>=0)caches.delete(c);});});};"
        "if('requestIdleCallback'in window){requestIdleCallback(cleanup,{timeout:1500});}else{setTimeout(cleanup,600);}})();"
    )
    html = (
        f'<!DOCTYPE html><html lang="id"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1.0"><base href="/"><title>{page_title}</title>'
        f"{_preload_tags(directory)}<style>html,body{{margin:0;height:100%;background:#ffffff;overflow:hidden;}}</style>"
        '<link rel="icon" type="image/png" href="favicon.png"><link rel="manifest" href="manifest.json"></head>'
        f'<body><script>{script}</script><script src="assets/vendor/livekit-client.umd.min.js" defer></script><script src="flutter_bootstrap.js" async fetchpriority="high"></script></body></html>'
    )
    return html.encode("utf-8")


class FlutterHandler(http.server.SimpleHTTPRequestHandler):
    default_route: str = "/"

    def __init__(self, *args, **kwargs):
        self._explicit_cache_control = False
        super().__init__(*args, directory=str(DIRECTORY), **kwargs)

    def send_header(self, keyword, value):
        if keyword.lower() == "cache-control":
            self._explicit_cache_control = True
        super().send_header(keyword, value)

    def _send_bytes(
        self, raw: bytes, ctype: str, *, cache_control: str | None = None, encoding: str | None = None
    ) -> None:
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        if encoding:
            self.send_header("Content-Encoding", encoding)
            self.send_header("Vary", "Accept-Encoding")
        if cache_control:
            self.send_header("Cache-Control", cache_control)
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Access-Control-Allow-Methods", "GET, HEAD, OPTIONS")
        req_hdrs = (self.headers.get("Access-Control-Request-Headers") or "").strip()
        if req_hdrs:
            self.send_header("Access-Control-Allow-Headers", req_hdrs)
        self.send_header("Access-Control-Max-Age", "600")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        self._explicit_cache_control = False
        route_path, encs = self.path.split("?", 1)[0], (self.headers.get("Accept-Encoding") or "").lower()
        if route_path in _APP_ROUTES:
            raw = build_dynamic_shell(Path(self.directory), route_path, default_route=self.default_route)
            if "gzip" in encs and len(raw) >= 1024:
                self._send_bytes(
                    _gzip_bytes(raw), "text/html; charset=utf-8", cache_control="no-store", encoding="gzip"
                )
            else:
                self._send_bytes(raw, "text/html; charset=utf-8", cache_control="no-store")
            return
        file_path = Path(self.translate_path(self.path))
        br_path = file_path.with_name(file_path.name + ".br")
        if (file_path.is_file() or br_path.is_file()) and file_path.suffix.lower() in _COMPRESS_EXTS:
            ctype = self.guess_type(str(file_path))
            cc = "public, max-age=3600" if route_path.startswith(("/canvaskit/", "/assets/")) else None
            if (
                "br" in encs
                and br_path.is_file()
                and (not file_path.is_file() or br_path.stat().st_mtime_ns >= file_path.stat().st_mtime_ns)
            ):
                self._send_bytes(br_path.read_bytes(), ctype, cache_control=cc, encoding="br")
                return
            if file_path.is_file() and "gzip" in encs:
                st = file_path.stat()
                key = (str(file_path), st.st_mtime_ns, st.st_size)
                gz = _GZ_CACHE.get(key)
                if gz is None:
                    if len(_GZ_CACHE) > 256:
                        _GZ_CACHE.clear()
                    gz = _gzip_bytes(file_path.read_bytes())
                    _GZ_CACHE[key] = gz
                self._send_bytes(gz, ctype, cache_control=cc, encoding="gzip")
                return
            if file_path.is_file():
                self._send_bytes(file_path.read_bytes(), ctype, cache_control=cc)
                return
        super().do_GET()

    def end_headers(self):
        if not self._explicit_cache_control:
            self.send_header("Cache-Control", "no-cache")
        origin = (self.headers.get("Origin") or "").strip()
        if origin and _LOOPBACK_ORIGIN_RE.match(origin):
            self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Vary", "Origin")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "strict-origin-when-cross-origin")
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "credentialless")
        super().end_headers()


def run(port: int | None = None, *, default_route: str | None = None):
    parser = argparse.ArgumentParser(description="Serve Commensys Flutter Web dynamic shell and bundle.")
    parser.add_argument("--port", type=int, default=PORT, help="TCP loopback port to bind.")
    parser.add_argument("--default-route", type=str, default="/", help="Default Flutter route for root path '/'.")
    args, _ = parser.parse_known_args()
    listen_port = port if port is not None else args.port
    resolved_route = default_route if default_route is not None else args.default_route
    handler_cls = type("BoundFlutterHandler", (FlutterHandler,), {"default_route": resolved_route})
    host = os.environ.get("COMMENCYS_BIND_HOST", "127.0.0.1").strip() or "127.0.0.1"
    label = (
        "Mobile HomeScreen Dummy & Notification Bar" if resolved_route == "/phone-dummy" else "Flutter Reporter Client"
    )
    with http.server.ThreadingHTTPServer((host, listen_port), handler_cls) as httpd:
        print(f"{label} running at http://{host}:{listen_port}/")
        httpd.serve_forever()


if __name__ == "__main__":
    run()
