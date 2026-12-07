"""Canonical Flutter Web Wasm + Brotli preview builder with strict zero-HTML cleanup."""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[3]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from backend.pycache_pipeline import configure_pycache  # noqa: E402

configure_pycache(ROOT)

WEB_DIR = ROOT / "web"
BUILD_WEB_DIR = ROOT / "build" / "web"
_BR_EXTS = {".html", ".js", ".mjs", ".wasm", ".json", ".css", ".svg", ".ttf", ".otf", ".frag"}
_SOURCE_MAP_RE = re.compile(r"(?m)^\s*//#\s*sourceMappingURL=([^\s]+)\s*$\r?\n?")
_TEMP_INDEX_HTML = (
    '<!DOCTYPE html><html lang="id"><head><meta charset="utf-8">'
    '<meta name="viewport" content="width=device-width,initial-scale=1.0">'
    '<base href="/"><title>Commensys</title></head>'
    '<body style="margin:0;background:#ffffff;">'
    '<script src="flutter_bootstrap.js" async></script></body></html>\n'
)


def compress_brotli_tree(target_dir: Path, *, quality: int = 11) -> int:
    """Compress eligible bundle assets alongside originals as .br siblings."""
    if not target_dir.is_dir():
        return 0
    try:
        import brotli as brotli_mod  # type: ignore[import-not-found]
    except ImportError:
        brotli_mod = None
    brotli_bin = shutil.which("brotli")
    if brotli_mod is None and not brotli_bin:
        print("Brotli library/CLI not installed; skipping .br generation.", file=sys.stderr)
        return 0
    written = 0
    for asset in target_dir.rglob("*"):
        if not asset.is_file() or asset.suffix.lower() not in _BR_EXTS:
            continue
        br_path = asset.with_name(asset.name + ".br")
        if brotli_mod is not None:
            br_path.write_bytes(brotli_mod.compress(asset.read_bytes(), quality=quality))
        else:
            subprocess.run([str(brotli_bin), "-f", "-q", str(quality), "-o", str(br_path), str(asset)], check=True)  # noqa: S603
        written += 1
    return written


def cleanup_static_html_artifacts(web_dir: Path | None = None, build_dir: Path | None = None) -> list[str]:
    """Remove any ephemeral .html files in web/ or build/web/ after preview builds."""
    removed: list[str] = []
    for base in (web_dir or WEB_DIR, build_dir or BUILD_WEB_DIR):
        if not base.exists():
            continue
        for html_file in base.rglob("*.html"):
            html_file.unlink(missing_ok=True)
            removed.append(html_file.relative_to(ROOT).as_posix() if html_file.is_relative_to(ROOT) else str(html_file))
    return removed


def strip_missing_source_maps(target_dir: Path) -> int:
    """Strip dangling //# sourceMappingURL directives whose .map sibling is absent."""
    if not target_dir.is_dir():
        return 0
    cleaned = 0
    for asset in target_dir.rglob("*"):
        if not asset.is_file() or asset.suffix.lower() not in {".js", ".mjs"}:
            continue
        text = asset.read_text(encoding="utf-8", errors="ignore")
        if "sourceMappingURL=" not in text:
            continue
        parent_dir = asset.parent
        updated = _SOURCE_MAP_RE.sub(lambda m, p=parent_dir: m.group(0) if (p / m.group(1)).is_file() else "", text)
        if updated != text:
            asset.write_text(updated, encoding="utf-8")
            cleaned += 1
    return cleaned


def build_wasm_preview(
    *,
    api_url: str = "http://127.0.0.1:8000",
    skip_build: bool = False,
    brotli_quality: int = 11,
) -> dict[str, int | list[str]]:
    """Build Flutter Web --wasm bundle, generate .br assets, and purge static .html artifacts."""
    temp_index = WEB_DIR / "index.html"
    existed_before = temp_index.exists()
    prior_bytes = temp_index.read_bytes() if existed_before else None
    try:
        if not skip_build:
            flutter_exe = shutil.which("flutter")
            if not flutter_exe:
                raise RuntimeError("Flutter CLI executable not found on PATH.")
            if BUILD_WEB_DIR.exists():
                for stale_br in BUILD_WEB_DIR.rglob("*.br"):
                    stale_br.unlink()
            temp_index.write_text(_TEMP_INDEX_HTML, encoding="utf-8")
            cmd = [
                flutter_exe,
                "build",
                "web",
                "--wasm",
                "-O4",
                "--no-web-resources-cdn",
                f"--dart-define=API_BASE={api_url}",
                f"--dart-define=COMMENCYS_API_URL={api_url}",
            ]
            subprocess.run(cmd, cwd=str(ROOT), check=True)  # noqa: S603
        strip_missing_source_maps(BUILD_WEB_DIR)
        br_count = compress_brotli_tree(BUILD_WEB_DIR, quality=brotli_quality)
    finally:
        if existed_before and prior_bytes is not None:
            temp_index.write_bytes(prior_bytes)
        else:
            temp_index.unlink(missing_ok=True)
        removed = cleanup_static_html_artifacts()
    return {"compressed_br": br_count, "removed_html": removed}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Build Commensys Flutter Web Wasm + .br preview without static HTML.")
    parser.add_argument(
        "--api-url", default="http://127.0.0.1:8000", help="Default COMMENCYS_API_URL compiled into Wasm."
    )
    parser.add_argument(
        "--skip-build", action="store_true", help="Only run .br compression and HTML cleanup on build/web."
    )
    parser.add_argument("--brotli-quality", type=int, default=11, choices=range(1, 12))
    args = parser.parse_args(argv)
    summary = build_wasm_preview(api_url=args.api_url, skip_build=args.skip_build, brotli_quality=args.brotli_quality)
    print(f"Preview build ready: compressed_br={summary['compressed_br']}, removed_html={summary['removed_html']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
