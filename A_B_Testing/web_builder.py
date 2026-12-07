"""Ephemeral static-HTML-free Flutter Web bundle builder for A/B local sandbox."""

from __future__ import annotations

from contextlib import contextmanager
from pathlib import Path
import shutil
import subprocess
from typing import Iterator

_TEMP_WEB_HTML = (
    "<!DOCTYPE html><html><head><base href=\"/\"><meta charset=\"UTF-8\">"
    "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1.0\">"
    "<title>Commensys</title><link rel=\"manifest\" href=\"manifest.json\"></head>"
    "<body><script src=\"flutter_bootstrap.js\" async></script></body></html>"
)


@contextmanager
def _temporary_web_bootstrap(repo_root: Path) -> Iterator[None]:
    """Create web/index.html only during flutter build web, then purge static HTML artifacts."""
    web_html = repo_root / "web" / "index.html"
    created = not web_html.exists()
    if created:
        web_html.write_text(_TEMP_WEB_HTML, encoding="utf-8")
    try:
        yield
    finally:
        if created and web_html.exists():
            web_html.unlink()
        built_html = repo_root / "build" / "web" / "index.html"
        if built_html.exists():
            built_html.unlink()


def ensure_web_bundle(repo_root: Path, *, force_rebuild: bool = False) -> Path:
    """Ensure build/web/main.dart.js exists while leaving zero static HTML files on disk."""
    out_dir = repo_root / "build" / "web"
    main_js = out_dir / "main.dart.js"
    if main_js.is_file() and not force_rebuild:
        built_html = out_dir / "index.html"
        if built_html.exists():
            built_html.unlink()
        return out_dir

    flutter_bin = shutil.which("flutter")
    if not flutter_bin:
        raise FileNotFoundError(
            "Flutter SDK was not found in PATH while build/web/main.dart.js is missing. "
            "Install Flutter or run `flutter pub get` first."
        )
    with _temporary_web_bootstrap(repo_root):
        cmd = [flutter_bin, "build", "web", "--release", "--no-pub"]
        subprocess.run(cmd, cwd=str(repo_root), check=True)
    if not main_js.is_file():
        raise RuntimeError(f"Expected Flutter web bundle missing at {main_js}")
    return out_dir
