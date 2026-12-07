"""Scheduled PostgreSQL backup pipeline: pg_dump -> gzip -> age encryption -> Cloudflare R2."""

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
from typing import Any

_REPO_ROOT = Path(__file__).resolve().parents[3]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from backend.app.persistence.db import build_effective_database_url  # noqa: E402
from backend.scripts.ops.r2_ops_client import BackupR2Config, R2BackupClient  # noqa: E402
from backend.scripts.ops.replay_tombstones import export_tombstones_postgres  # noqa: E402

DumpFn = Callable[[str], bytes]
EncryptFn = Callable[[bytes, str], bytes]
ExportTombstonesFn = Callable[[str], list[dict[str, Any]]]


def run_pg_dump_plain(dsn: str) -> bytes:
    """Execute pg_dump --format=plain --no-owner --no-privileges using resolved binary path."""
    pg_dump_bin = shutil.which("pg_dump")
    if not pg_dump_bin:
        raise RuntimeError("pg_dump binary is not installed on PATH.")
    conninfo = build_effective_database_url(dsn, os.environ)
    proc = subprocess.run(  # noqa: S603  # nosec B603
        [pg_dump_bin, "--format=plain", "--no-owner", "--no-privileges", "--clean", "--if-exists", conninfo],
        capture_output=True,
        check=False,
        timeout=600,
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()[:240]
        raise RuntimeError(f"pg_dump failed (exit {proc.returncode}): {err}")
    return proc.stdout


def encrypt_bytes_with_age(raw: bytes, age_public_key: str) -> bytes:
    """Encrypt bytes using the age CLI and an X25519 recipient public key."""
    age_bin = shutil.which("age")
    if not age_bin:
        raise RuntimeError("age CLI binary is not installed on PATH.")
    recipient = age_public_key.strip()
    if not recipient.startswith("age1"):
        raise ValueError("BACKUP_AGE_PUBLIC_KEY must be a valid age1... public recipient key.")
    proc = subprocess.run(  # noqa: S603  # nosec B603
        [age_bin, "-r", recipient],
        input=raw,
        capture_output=True,
        check=False,
        timeout=300,
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()[:240]
        raise RuntimeError(f"age encryption failed (exit {proc.returncode}): {err}")
    return proc.stdout


def run_postgres_backup(
    *,
    dsn: str,
    age_public_key: str,
    r2_client: R2BackupClient | None = None,
    output_dir: Path | None = None,
    retention_days: int = 30,
    now: datetime | None = None,
    dump_fn: DumpFn = run_pg_dump_plain,
    encrypt_fn: EncryptFn = encrypt_bytes_with_age,
    export_tombstones_fn: ExportTombstonesFn = export_tombstones_postgres,
) -> dict[str, Any]:
    """Run full backup cycle: dump -> gzip -> age encrypt -> upload/write + manifest + tombstone ledger + prune."""
    ts = (now or datetime.now(UTC)).astimezone(UTC)
    stamp = ts.strftime("%Y%m%dT%H%M%SZ")
    prefix = "backups/postgres"
    dump_key = f"{prefix}/commensys-{stamp}.sql.gz.age"
    manifest_key = f"{prefix}/commensys-{stamp}.manifest.json"
    tombstones_key = f"{prefix}/tombstones-latest.json.age"

    raw_sql = dump_fn(dsn)
    if not raw_sql:
        raise RuntimeError("pg_dump produced empty SQL output.")
    gz_bytes = gzip.compress(raw_sql, compresslevel=6)
    encrypted_dump = encrypt_fn(gz_bytes, age_public_key)
    dump_sha256 = hashlib.sha256(encrypted_dump).hexdigest()

    tombstones = export_tombstones_fn(dsn)
    tombstone_json = json.dumps({"exported_at": ts.isoformat(), "tombstones": tombstones}, indent=2).encode("utf-8")
    encrypted_tombstones = encrypt_fn(tombstone_json, age_public_key)
    tombstones_sha256 = hashlib.sha256(encrypted_tombstones).hexdigest()

    manifest = {
        "schema_version": "commensys-backup-manifest-v1",
        "created_at": ts.isoformat(),
        "backup_key": dump_key,
        "backup_sha256": dump_sha256,
        "backup_bytes": len(encrypted_dump),
        "raw_sql_bytes": len(raw_sql),
        "gzip_bytes": len(gz_bytes),
        "tombstones_key": tombstones_key,
        "tombstones_sha256": tombstones_sha256,
        "tombstone_count": len(tombstones),
        "retention_days": int(retention_days),
        "redis_policy": "cache_only_not_backed_up",
    }
    manifest_bytes = json.dumps(manifest, indent=2).encode("utf-8")

    pruned: list[str] = []
    if output_dir is not None:
        output_dir.mkdir(parents=True, exist_ok=True)
        (output_dir / Path(dump_key).name).write_bytes(encrypted_dump)
        (output_dir / Path(manifest_key).name).write_bytes(manifest_bytes)
        (output_dir / Path(tombstones_key).name).write_bytes(encrypted_tombstones)

    if r2_client is not None:
        r2_client.put_object(dump_key, encrypted_dump, content_type="application/octet-stream")
        r2_client.put_object(tombstones_key, encrypted_tombstones, content_type="application/octet-stream")
        r2_client.put_object(manifest_key, manifest_bytes, content_type="application/json")
        pruned = r2_client.prune_expired_backups(prefix=f"{prefix}/", retention_days=retention_days, now=ts)

    return {"ok": True, "manifest": manifest, "manifest_key": manifest_key, "pruned_keys": pruned}


def main() -> int:
    parser = argparse.ArgumentParser(description="Create age-encrypted PostgreSQL backup and upload to R2.")
    parser.add_argument("--dsn", default="", help="Source PostgreSQL read-only or app DSN")
    parser.add_argument("--retention-days", type=int, default=30)
    parser.add_argument("--output-dir", default="", help="Optional local output directory for dry-run/staging")
    parser.add_argument("--no-upload", action="store_true", help="Skip R2 upload and write only to --output-dir")
    args = parser.parse_args()

    dsn = (args.dsn or os.environ.get("BACKUP_DATABASE_URL") or os.environ.get("DATABASE_URL") or "").strip()
    age_pub = (os.environ.get("BACKUP_AGE_PUBLIC_KEY") or "").strip()
    if not dsn or not age_pub:
        raise SystemExit("BACKUP_DATABASE_URL (or --dsn) and BACKUP_AGE_PUBLIC_KEY are required.")

    out_dir = Path(args.output_dir) if args.output_dir else (Path(tempfile.mkdtemp()) if args.no_upload else None)
    if args.no_upload:
        report = run_postgres_backup(
            dsn=dsn,
            age_public_key=age_pub,
            output_dir=out_dir,
            retention_days=args.retention_days,
        )
    else:
        with R2BackupClient(BackupR2Config.from_env()) as client:
            report = run_postgres_backup(
                dsn=dsn,
                age_public_key=age_pub,
                r2_client=client,
                output_dir=out_dir,
                retention_days=args.retention_days,
            )
    print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
