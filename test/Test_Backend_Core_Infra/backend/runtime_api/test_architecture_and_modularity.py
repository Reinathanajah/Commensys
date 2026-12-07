"""Automated architecture, import hygiene, cohesion ceiling, anti-cramming, and folder-bloat checks."""

from __future__ import annotations

import ast
import re
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[4]

BAD_IMPORT_RE = re.compile(r"^\s*(?:from|import)\s+(?:app|scripts)(?:\.|\s|$)", re.MULTILINE)
MAX_COHESION_LOC = 350
MAX_DIRECT_FILES_PER_DIR = 20


def _line_count(path: Path) -> int:
    return len(path.read_text(encoding="utf-8", errors="ignore").splitlines())


def test_python_imports_use_canonical_backend_package_prefix() -> None:
    offenders: list[str] = []
    for base in (ROOT / "test", ROOT / "backend" / "scripts", ROOT / "dummy" / "backend"):
        if not base.exists():
            continue
        for py in base.rglob("*.py"):
            if "__pycache__" in py.parts:
                continue
            text = py.read_text(encoding="utf-8")
            if BAD_IMPORT_RE.search(text):
                offenders.append(py.relative_to(ROOT).as_posix())
    assert not offenders, f"Bare 'app'/'scripts' imports found: {offenders}"


def test_functional_dart_files_obey_cohesion_loc_ceiling() -> None:
    violations: list[str] = []
    for base in (ROOT / "lib", ROOT / "dummy" / "lib"):
        if not base.exists():
            continue
        for dart_file in base.rglob("*.dart"):
            loc = _line_count(dart_file)
            if loc > MAX_COHESION_LOC:
                violations.append(f"{dart_file.relative_to(ROOT).as_posix()}: {loc} LOC")
    assert not violations, f"Dart files > {MAX_COHESION_LOC} LOC: {violations}"


def test_functional_js_and_mjs_files_obey_cohesion_loc_ceiling() -> None:
    violations: list[str] = []
    for base in (ROOT / "web", ROOT / "tools"):
        if not base.exists():
            continue
        for asset in list(base.rglob("*.js")) + list(base.rglob("*.mjs")):
            rel = asset.relative_to(ROOT).as_posix()
            if rel.startswith("web/assets/") or asset.name == "leaflet.js":
                continue
            loc = _line_count(asset)
            if loc > MAX_COHESION_LOC:
                violations.append(f"{rel}: {loc} LOC")
    assert not violations, f"JS/MJS files > {MAX_COHESION_LOC} LOC: {violations}"


def test_modular_backend_subpackages_obey_cohesion_ceiling_without_line_cramming() -> None:
    subpackages = (
        "admin",
        "audit",
        "auth",
        "cache",
        "matching",
        "media",
        "moderation",
        "persistence",
        "presence",
        "realtime",
        "routers",
        "routing",
        "schema_models",
        "security_guard",
        "triage",
        "workflow",
    )
    loc_violations: list[str] = []
    cram_violations: list[str] = []
    targets: list[Path] = [ROOT / "backend" / "app" / m for m in ("config.py", "main.py", "security.py")]
    for pkg in subpackages:
        base = ROOT / "backend" / "app" / pkg
        if base.exists():
            targets.extend(p for p in base.rglob("*.py") if "__pycache__" not in p.parts)
    for py_file in targets:
        text = py_file.read_text(encoding="utf-8")
        loc = len(text.splitlines())
        rel = py_file.relative_to(ROOT).as_posix()
        if loc > MAX_COHESION_LOC:
            loc_violations.append(f"{rel}: {loc} LOC")
        tree = ast.parse(text, filename=rel)
        for node in ast.walk(tree):
            body = getattr(node, "body", None)
            if isinstance(body, list) and len(body) >= 2:
                seen_lines: set[int] = set()
                for stmt in body:
                    ln = getattr(stmt, "lineno", None)
                    if ln is not None and ln in seen_lines:
                        cram_violations.append(f"{rel}:{ln} (multiple statements on one line)")
                        break
                    if ln is not None:
                        seen_lines.add(ln)
    assert not loc_violations, f"Backend Python files > {MAX_COHESION_LOC} LOC: {loc_violations}"
    assert not cram_violations, f"Line-cramming detected in backend Python files: {cram_violations}"


def test_directories_stay_modular_without_excessive_flat_file_bloat() -> None:
    bloated: list[str] = []
    for base_name in ("lib", "backend", "dummy", "web", "test", "DocsArchive"):
        base = ROOT / base_name
        if not base.exists():
            continue
        for directory in [base, *base.rglob("*")]:
            if not directory.is_dir():
                continue
            rel = directory.relative_to(ROOT).as_posix()
            if "__pycache__" in directory.parts or "node_modules" in directory.parts:
                continue
            direct_files = [p for p in directory.iterdir() if p.is_file()]
            if len(direct_files) > MAX_DIRECT_FILES_PER_DIR:
                bloated.append(f"{rel}: {len(direct_files)} direct files")
    assert not bloated, f"Over-bloated directories (>{MAX_DIRECT_FILES_PER_DIR} direct files): {bloated}"


def test_no_static_html_files_remain_in_source_surfaces() -> None:
    found: list[str] = []
    for folder in ("web", "backend", "lib", "dummy", "tools", ".local", "demo"):
        base = ROOT / folder
        if base.exists():
            found.extend(p.relative_to(ROOT).as_posix() for p in base.rglob("*.html") if "node_modules" not in p.parts)
    legacy_bundles = [p.relative_to(ROOT).as_posix() for p in (ROOT / "web" / "assets").glob("index-*")] if (ROOT / "web" / "assets").exists() else []
    assert not found, f"Static HTML files must be eliminated: {found}"
    assert not legacy_bundles, f"Legacy Vite bundles must be eliminated: {legacy_bundles}"


def test_centralized_pycache_prefix_and_no_scattered_pycache_dirs() -> None:
    expected_prefix = (ROOT / ".pycache" / "bytecode").resolve()
    assert sys.pycache_prefix is not None, "sys.pycache_prefix must point inside .pycache/bytecode"
    assert Path(sys.pycache_prefix).resolve() == expected_prefix
    for sub in ("bytecode", "bytecode/backend", "bytecode/test", "pytest", "compileall"):
        assert (ROOT / ".pycache" / sub).is_dir(), f"Missing organized .pycache/{sub} folder"

    assert not (ROOT / ".pytest_cache").exists(), "Legacy root .pytest_cache must not exist"
    stray: list[str] = []
    for folder in ("backend", "dummy", "test", "DocsArchive", "lib", "tools", "web"):
        base = ROOT / folder
        if base.exists():
            stray.extend(p.relative_to(ROOT).as_posix() for p in base.rglob("__pycache__"))
    assert not stray, f"Scattered __pycache__ folders found: {stray}"


def test_fastapi_app_state_di_container_exposes_core_services() -> None:
    from types import SimpleNamespace

    from backend.app import main
    from backend.app.runtime import get_app_runtime

    assert main.app.state.runtime is not None
    assert main.app.state.database is main._database
    assert main.app.state.broadcaster is main._broadcaster
    assert main.app.state.auth_service is not None
    assert main.app.state.admin_control is not None
    assert main.app.state.presence_service is not None
    assert main.app.state.moderation_service is not None
    assert main.app.state.audit_archiver is not None
    fake_req = SimpleNamespace(app=main.app)
    assert get_app_runtime(fake_req) is main.app.state.runtime
