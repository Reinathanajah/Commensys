"""Idempotent PostgreSQL 16 + PostGIS migration runner for CI & Neon/Docker bootstrap."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import sys

_REPO_ROOT = Path(__file__).resolve().parents[2]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from backend.app.config import Settings  # noqa: E402
from backend.app.persistence.db import build_effective_database_url  # noqa: E402
from backend.scripts.neon_dsn import collect_api_key_flags, resolve_neon_migration_dsn  # noqa: E402

_PG18_META_RE = re.compile(r"^\s*(?:\\(?:un)?restrict\b.*|SET\s+transaction_timeout\s*=\s*0\s*;)\s*$", re.IGNORECASE)
_MIGRATIONS_DIR = _REPO_ROOT / "backend" / "migrations"


def prepare_migration_sql(raw_sql: str) -> str:
    """Strip pg_dump 18-only directives so SQL applies cleanly on PostgreSQL 16."""
    cleaned = [line for line in raw_sql.splitlines() if not _PG18_META_RE.match(line)]
    return "\n".join(cleaned).strip() + "\n"


def list_migration_files(migrations_dir: Path = _MIGRATIONS_DIR, *, skip_roles: bool = False) -> list[Path]:
    files = sorted((p for p in migrations_dir.rglob("*.sql") if p.is_file()), key=lambda p: (p.name, p.as_posix()))
    if skip_roles:
        files = [p for p in files if not p.name.startswith("000_")]
    return files


def _record_migration(conn: object, filename: str, checksum: str) -> None:
    conn.execute(  # type: ignore[attr-defined]
        "INSERT INTO public.schema_migrations (filename, checksum, applied_at) VALUES (%s, %s, NOW()) "
        "ON CONFLICT (filename) DO UPDATE SET checksum = EXCLUDED.checksum, applied_at = NOW()",
        (filename, checksum),
    )


def apply_migrations(
    dsn: str,
    *,
    migrations_dir: Path = _MIGRATIONS_DIR,
    skip_roles: bool = False,
    force: bool = False,
) -> list[str]:
    """Execute ordered SQL migration scripts idempotently and verify PostGIS availability."""
    import psycopg

    conninfo = build_effective_database_url(dsn, os.environ)
    applied: list[str] = []
    with psycopg.connect(conninfo, autocommit=True) as conn:
        conn.execute("SET search_path TO public")
        has_incidents = bool(conn.execute("SELECT to_regclass('public.incidents') IS NOT NULL").fetchone()[0])
        has_tracking = bool(conn.execute("SELECT to_regclass('public.schema_migrations') IS NOT NULL").fetchone()[0])
        conn.execute(
            "CREATE TABLE IF NOT EXISTS public.schema_migrations ("
            "filename TEXT PRIMARY KEY, checksum TEXT NOT NULL DEFAULT '', "
            "applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW())"
        )
        tracked = {
            r[0]: r[1] for r in conn.execute("SELECT filename, checksum FROM public.schema_migrations").fetchall()
        }

        for sql_path in list_migration_files(migrations_dir, skip_roles=skip_roles):
            sql_text = prepare_migration_sql(sql_path.read_text(encoding="utf-8"))
            if not sql_text.strip():
                continue
            checksum = hashlib.sha256(sql_text.encode("utf-8")).hexdigest()
            if (
                sql_path.name == "001_initial_schema.sql"
                and has_incidents
                and not has_tracking
                and sql_path.name not in tracked
            ):
                _record_migration(conn, sql_path.name, checksum)
                continue
            if not force and tracked.get(sql_path.name) == checksum:
                continue
            conn.execute("SET search_path TO public")
            conn.execute(sql_text)
            conn.execute("SET search_path TO public")
            _record_migration(conn, sql_path.name, checksum)
            applied.append(sql_path.name)

        conn.execute("SET search_path TO public")
        row = conn.execute("SELECT extversion FROM pg_extension WHERE extname = 'postgis'").fetchone()
        if not row or not row[0]:
            raise RuntimeError("PostGIS extension is missing after migrations.")
    return applied


def resolve_migration_dsn(args: argparse.Namespace, settings: Settings) -> tuple[str, dict[str, str] | None]:
    explicit = (args.dsn or os.environ.get("COMMENCYS_MIGRATE_URL", "")).strip()
    if explicit and not args.use_neon_api:
        return explicit, None
    if args.use_neon_api or settings.neon_api_key.get_secret_value().strip():
        return resolve_neon_migration_dsn(settings, role_name=args.neon_role, project_id=args.neon_project)
    raise SystemExit("Missing --dsn, COMMENCYS_MIGRATE_URL, or NEON_API_KEY.")


def main() -> int:
    parser = argparse.ArgumentParser(description="Apply Commensys PostgreSQL + PostGIS migrations")
    parser.add_argument("--dsn", default="", help="Target PostgreSQL admin/migrator DSN")
    parser.add_argument("--use-neon-api", action="store_true", help="Resolve Neon owner DSN via NEON_API_KEY")
    parser.add_argument("--neon-project", default="", help="Explicit Neon project ID override")
    parser.add_argument("--neon-role", default="commencys_owner", help="Preferred Neon migration role")
    parser.add_argument("--skip-roles", action="store_true", help="Skip 000_init_roles.sql (managed cloud roles)")
    parser.add_argument("--force", action="store_true", help="Re-apply additive migrations already tracked")
    parser.add_argument("--check-api-keys", action="store_true", help="Print boolean API-key readiness summary")
    args = parser.parse_args()
    settings = Settings()
    if args.check_api_keys:
        print(f"API key flags: {json.dumps(collect_api_key_flags(settings), sort_keys=True)}")
    dsn, meta = resolve_migration_dsn(args, settings)
    if meta:
        print(f"Neon target: project={meta['project_id']} db={meta['database_name']} role={meta['role_name']}")
    applied = apply_migrations(dsn, skip_roles=args.skip_roles, force=args.force)
    if applied:
        print(f"Applied {len(applied)} migrations: {', '.join(applied)}")
    else:
        print("Database schema already up to date (0 new migrations needed).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
