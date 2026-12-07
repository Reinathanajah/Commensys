"""Monthly disaster-recovery restore drill: decrypt R2 backup -> PostGIS restore -> migrate -> replay tombstones -> smoke -> RTO/RPO."""

from __future__ import annotations

import argparse
from collections.abc import Callable
from datetime import UTC, datetime
import gzip
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess  # nosec B404
import sys
import tempfile
import time
from typing import Any

_REPO_ROOT = Path(__file__).resolve().parents[3]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from backend.app.persistence.db import build_effective_database_url  # noqa: E402
from backend.scripts.apply_migrations import apply_migrations  # noqa: E402
from backend.scripts.ops.r2_ops_client import BackupR2Config, R2BackupClient  # noqa: E402
from backend.scripts.ops.replay_tombstones import replay_tombstones_postgres  # noqa: E402

DecryptFn = Callable[[bytes, str], bytes]
RestoreSqlFn = Callable[[str, bytes], None]


def decrypt_bytes_with_age(ciphertext: bytes, age_secret_key: str) -> bytes:
    """Decrypt age ciphertext using an ephemeral identity file (never printed to logs)."""
    age_bin = shutil.which("age")
    if not age_bin:
        raise RuntimeError("age CLI binary is not installed on PATH.")
    secret = age_secret_key.strip()
    if not secret:
        raise ValueError("BACKUP_AGE_SECRET_KEY is empty.")
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", delete=False) as key_file:
        key_file.write(secret + "\n")
        key_path = Path(key_file.name)
    try:
        proc = subprocess.run(  # noqa: S603  # nosec B603
            [age_bin, "-d", "-i", str(key_path)],
            input=ciphertext,
            capture_output=True,
            check=False,
            timeout=300,
        )
    finally:
        key_path.unlink(missing_ok=True)
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()[:240]
        raise RuntimeError(f"age decryption failed (exit {proc.returncode}): {err}")
    return proc.stdout


def restore_plain_sql_with_psql(target_dsn: str, raw_sql: bytes) -> None:
    """Restore plain SQL dump into a target PostgreSQL/PostGIS database via psql."""
    psql_bin = shutil.which("psql")
    if not psql_bin:
        raise RuntimeError("psql binary is not installed on PATH.")
    conninfo = build_effective_database_url(target_dsn, os.environ)
    proc = subprocess.run(  # noqa: S603  # nosec B603
        [psql_bin, "-v", "ON_ERROR_STOP=1", conninfo],
        input=raw_sql,
        capture_output=True,
        check=False,
        timeout=600,
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()[:240]
        raise RuntimeError(f"psql restore failed (exit {proc.returncode}): {err}")


def verify_restored_postgres_smoke(target_dsn: str) -> dict[str, Any]:
    """Run read-only smoke verification on the restored PostGIS instance."""
    import psycopg

    conninfo = build_effective_database_url(target_dsn, os.environ)
    with psycopg.connect(conninfo) as conn:
        pg_ver = str(conn.execute("SHOW server_version").fetchone()[0])
        pgis_row = conn.execute("SELECT extversion FROM pg_extension WHERE extname = 'postgis'").fetchone()
        table_count = int(
            conn.execute("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'public'").fetchone()[0]
        )
        tombstone_count = int(conn.execute("SELECT COUNT(*) FROM public.deleted_account_tombstones").fetchone()[0])
        resurrected = int(
            conn.execute(
                "SELECT COUNT(*) FROM public.users u JOIN public.deleted_account_tombstones t ON u.id = t.user_id"
            ).fetchone()[0]
        )
    if resurrected > 0:
        raise RuntimeError(f"PDP violation: {resurrected} tombstoned user(s) still present after replay!")
    return {
        "server_version": pg_ver,
        "postgis_version": str(pgis_row[0]) if pgis_row else None,
        "public_table_count": table_count,
        "tombstone_count": tombstone_count,
        "resurrected_users": resurrected,
    }


def _load_artifacts_from_dir(backup_dir: Path) -> tuple[dict[str, Any], bytes, bytes | None]:
    manifests = sorted(backup_dir.glob("*.manifest.json"), reverse=True)
    if not manifests:
        raise RuntimeError(f"No backup manifest found in {backup_dir}")
    manifest = json.loads(manifests[0].read_text(encoding="utf-8"))
    dump_bytes = (backup_dir / Path(manifest["backup_key"]).name).read_bytes()
    tomb_path = backup_dir / Path(manifest.get("tombstones_key") or "tombstones-latest.json.age").name
    tomb_bytes = tomb_path.read_bytes() if tomb_path.is_file() else None
    return manifest, dump_bytes, tomb_bytes


def _load_artifacts_from_r2(client: R2BackupClient) -> tuple[dict[str, Any], bytes, bytes | None]:
    objects = client.list_objects(prefix="backups/postgres/")
    manifests = [key for key, _ in objects if key.endswith(".manifest.json")]
    if not manifests:
        raise RuntimeError("No backup manifests found in R2 prefix backups/postgres/.")
    manifest = json.loads(client.get_object(manifests[0]).decode("utf-8"))
    dump_bytes = client.get_object(str(manifest["backup_key"]))
    tomb_key = str(manifest.get("tombstones_key") or "")
    tomb_bytes = client.get_object(tomb_key) if tomb_key else None
    return manifest, dump_bytes, tomb_bytes


def run_restore_drill(
    *,
    target_dsn: str,
    age_secret_key: str,
    r2_client: R2BackupClient | None = None,
    backup_dir: Path | None = None,
    decrypt_fn: DecryptFn = decrypt_bytes_with_age,
    restore_sql_fn: RestoreSqlFn = restore_plain_sql_with_psql,
    migrate_fn: Callable[[str], list[str]] = lambda dsn: apply_migrations(dsn, skip_roles=False),
    replay_fn: Callable[[str, list[dict[str, Any]]], dict[str, Any]] = lambda dsn, ext: replay_tombstones_postgres(
        dsn, external_ledger=ext
    ),
    smoke_fn: Callable[[str], dict[str, Any]] = verify_restored_postgres_smoke,
    now: datetime | None = None,
) -> dict[str, Any]:
    """Execute end-to-end restore drill and compute measured RTO (seconds) and RPO (hours)."""
    t0 = time.perf_counter()
    now_dt = (now or datetime.now(UTC)).astimezone(UTC)

    if backup_dir is not None:
        manifest, enc_dump, enc_tomb = _load_artifacts_from_dir(backup_dir)
    elif r2_client is not None:
        manifest, enc_dump, enc_tomb = _load_artifacts_from_r2(r2_client)
    else:
        raise ValueError("Provide either backup_dir or r2_client.")

    actual_sha = hashlib.sha256(enc_dump).hexdigest()
    expected_sha = str(manifest.get("backup_sha256") or "")
    if expected_sha and actual_sha != expected_sha:
        raise RuntimeError("Backup SHA-256 integrity mismatch before decryption.")

    gz_bytes = decrypt_fn(enc_dump, age_secret_key)
    raw_sql = gzip.decompress(gz_bytes)
    restore_sql_fn(target_dsn, raw_sql)
    applied_migrations = migrate_fn(target_dsn)

    external_tombstones: list[dict[str, Any]] = []
    if enc_tomb is not None:
        tomb_plain = decrypt_fn(enc_tomb, age_secret_key)
        parsed_tomb = json.loads(tomb_plain.decode("utf-8"))
        if isinstance(parsed_tomb, dict) and isinstance(parsed_tomb.get("tombstones"), list):
            external_tombstones = [dict(x) for x in parsed_tomb["tombstones"] if isinstance(x, dict)]

    replay_report = replay_fn(target_dsn, external_tombstones)
    smoke_report = smoke_fn(target_dsn)
    rto_seconds = round(time.perf_counter() - t0, 2)

    created_raw = str(manifest.get("created_at") or "").replace("Z", "+00:00")
    try:
        created_dt = datetime.fromisoformat(created_raw).astimezone(UTC)
        rpo_hours = round(max(0.0, (now_dt - created_dt).total_seconds() / 3600.0), 2)
    except ValueError:
        rpo_hours = None

    return {
        "ok": True,
        "backup_key": manifest.get("backup_key"),
        "backup_created_at": manifest.get("created_at"),
        "rto_seconds": rto_seconds,
        "rpo_hours": rpo_hours,
        "applied_migrations": applied_migrations,
        "tombstone_replay": replay_report,
        "smoke": smoke_report,
        "redis_policy": "cache_only_not_restored",
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Run automated monthly PostgreSQL DR restore drill.")
    parser.add_argument("--target-dsn", required=True, help="Ephemeral PostGIS container DSN")
    parser.add_argument("--backup-dir", default="", help="Optional local backup dir instead of R2")
    args = parser.parse_args()

    age_sec = (os.environ.get("BACKUP_AGE_SECRET_KEY") or "").strip()
    if not age_sec:
        raise SystemExit("BACKUP_AGE_SECRET_KEY is required.")

    if args.backup_dir:
        report = run_restore_drill(
            target_dsn=args.target_dsn,
            age_secret_key=age_sec,
            backup_dir=Path(args.backup_dir),
        )
    else:
        with R2BackupClient(BackupR2Config.from_env()) as client:
            report = run_restore_drill(
                target_dsn=args.target_dsn,
                age_secret_key=age_sec,
                r2_client=client,
            )
    print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
