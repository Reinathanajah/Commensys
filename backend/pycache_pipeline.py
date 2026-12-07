"""Centralized Python bytecode & pytest cache pipeline configuration."""

from __future__ import annotations

import os
from pathlib import Path
import shutil
import sys

SKIP_SCAN_PARTS = frozenset({".git", ".venv", ".dart_tool", "build", "node_modules", ".pycache"})


def resolve_repo_root() -> Path:
    return Path(__file__).resolve().parent.parent


def ensure_pycache_dirs(repo_root: Path | None = None) -> dict[str, Path]:
    root = (repo_root or resolve_repo_root()).resolve()
    base = root / ".pycache"
    dirs = {
        "root": base,
        "bytecode": base / "bytecode",
        "backend_bytecode": base / "bytecode" / "backend",
        "test_bytecode": base / "bytecode" / "test",
        "pytest": base / "pytest",
        "compileall": base / "compileall",
    }
    for path in dirs.values():
        path.mkdir(parents=True, exist_ok=True)
    return dirs


def configure_pycache(repo_root: Path | None = None) -> Path:
    """Directs Python bytecode writes into `<repo>/.pycache/bytecode`."""
    dirs = ensure_pycache_dirs(repo_root)
    target = str(dirs["bytecode"])
    os.environ["PYTHONPYCACHEPREFIX"] = target
    sys.pycache_prefix = target
    return dirs["bytecode"]


def purge_stray_pycache(repo_root: Path | None = None) -> int:
    """Removes scattered `__pycache__` folders and root `.pytest_cache`."""
    root = (repo_root or resolve_repo_root()).resolve()
    removed = 0
    for candidate in sorted(root.rglob("__pycache__"), reverse=True):
        if any(part in SKIP_SCAN_PARTS for part in candidate.parts):
            continue
        if candidate.is_dir():
            shutil.rmtree(candidate, ignore_errors=True)
            removed += 1
    legacy_pytest = root / ".pytest_cache"
    if legacy_pytest.is_dir():
        shutil.rmtree(legacy_pytest, ignore_errors=True)
        removed += 1
    return removed
