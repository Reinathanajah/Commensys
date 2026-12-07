"""Purges stray `__pycache__`/`.pytest_cache` dirs and installs `.venv` startup hook."""

from __future__ import annotations

from pathlib import Path
import sys

REPO_ROOT = Path(__file__).resolve().parents[2]
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

from backend.pycache_pipeline import configure_pycache, purge_stray_pycache  # noqa: E402

PTH_LINE = (
    "import os, pathlib, sys; "
    "_r = next((d for d in (pathlib.Path(sys.prefix).parent, pathlib.Path.cwd()) "
    "if (d / 'pytest.ini').exists() and (d / 'backend').is_dir()), None); "
    "_t = str((_r / '.pycache' / 'bytecode').resolve()) if _r else None; "
    "(_t and (pathlib.Path(_t).mkdir(parents=True, exist_ok=True), "
    "os.environ.setdefault('PYTHONPYCACHEPREFIX', _t), setattr(sys, 'pycache_prefix', _t)))"
)


def install_venv_pth(repo_root: Path = REPO_ROOT) -> Path | None:
    for site_dir in (
        repo_root / ".venv" / "Lib" / "site-packages",
        *sorted((repo_root / ".venv" / "lib").glob("python*/site-packages")),
    ):
        if site_dir.is_dir():
            pth_file = site_dir / "commensys_pycache.pth"
            pth_file.write_text(PTH_LINE + "\n", encoding="utf-8")
            return pth_file
    return None


def main() -> None:
    bytecode_dir = configure_pycache(REPO_ROOT)
    removed = purge_stray_pycache(REPO_ROOT)
    pth_path = install_venv_pth(REPO_ROOT)
    print(f"Configured pycache -> {bytecode_dir} (removed {removed} stray dirs, pth={pth_path})")


if __name__ == "__main__":
    main()
