# Centralized Python Bytecode & Pytest Cache Directory

This directory consolidates **all** Python bytecode caches (`.pyc`) and pytest metadata caches so domain source folders (`backend/`, `test/`, `DocsArchive/`, etc.) remain completely free of scattered `__pycache__/` folders and `.pytest_cache/`.

## Subfolder Organization
- `bytecode/`: Target for `sys.pycache_prefix` / `PYTHONPYCACHEPREFIX` (automatically mirrors source trees under `bytecode/backend/`, `bytecode/test/`, etc.).
- `pytest/`: Target for pytest `cache_dir` configured in `pytest.ini`.
- `compileall/`: Staging/output area for centralized compilation tasks (`compileall` honors `sys.pycache_prefix`).

## Pipeline Integration (Tracked in Git)
- `backend/pycache_pipeline.py` & `backend/__init__.py`: Configure `sys.pycache_prefix` and `PYTHONPYCACHEPREFIX` on package load.
- `pytest.ini` & `test/conftest.py`: Configure `cache_dir = .pycache/pytest` and `sys.pycache_prefix` before any test module imports.
- `backend/scripts/clean_pycache.py`: Removes any stray `__pycache__/` or `.pytest_cache/` directories and syncs the `.venv` startup `.pth` hook (`commensys_pycache.pth`).
- `start_all_three_ports.bat` & `start_all_three_ports.sh`: Export `PYTHONPYCACHEPREFIX` to `.pycache/bytecode` before launching backend services.

All generated cache artifacts inside subdirectories are ignored by `.gitignore`, while the pipeline scripts and this folder structure remain tracked in Git.
