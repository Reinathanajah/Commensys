"""Idempotent post-restore UU PDP account deletion tombstone replay for PostgreSQL & SQLite."""

from __future__ import annotations

import argparse
from datetime import UTC, datetime
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import sys
from typing import Any

_REPO_ROOT = Path(__file__).resolve().parents[3]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from backend.app.persistence.db import build_effective_database_url  # noqa: E402


def _email_sha256(email: str) -> str:
    clean = str(email or "").strip().lower()
    return hashlib.sha256(clean.encode("utf-8")).hexdigest() if clean else ""


def _load_external_ledger(ledger_path: Path | None) -> list[dict[str, Any]]:
    if ledger_path is None or not ledger_path.is_file():
        return []
    parsed = json.loads(ledger_path.read_text(encoding="utf-8"))
    if isinstance(parsed, dict) and isinstance(parsed.get("tombstones"), list):
        return [dict(item) for item in parsed["tombstones"] if isinstance(item, dict) and item.get("user_id")]
    if isinstance(parsed, list):
        return [dict(item) for item in parsed if isinstance(item, dict) and item.get("user_id")]
    return []


def _merge_tombstones(
    db_rows: list[dict[str, Any]],
    external_rows: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    merged: dict[str, dict[str, Any]] = {}
    for row in [*db_rows, *external_rows]:
        uid = str(row.get("user_id") or "").strip()
        if not uid:
            continue
        merged[uid] = {
            "user_id": uid,
            "email_sha256": str(row.get("email_sha256") or "").strip().lower(),
            "deleted_at": str(row.get("deleted_at") or datetime.now(UTC).isoformat()),
            "reason": str(row.get("reason") or "self_delete"),
            "actor": str(row.get("actor") or "self"),
        }
    return list(merged.values())


def replay_tombstones_sqlite(
    sqlite_path: Path,
    *,
    external_ledger: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Replay account tombstones against a SQLite database so deleted accounts cannot resurrect."""
    now_iso = datetime.now(UTC).isoformat()
    conn = sqlite3.connect(str(sqlite_path))
    conn.row_factory = sqlite3.Row
    try:
        db_tombstones = [
            dict(r)
            for r in conn.execute(
                "SELECT user_id, email_sha256, deleted_at, reason, actor FROM deleted_account_tombstones"
            ).fetchall()
        ]
        entries = _merge_tombstones(db_tombstones, list(external_ledger or ()))
        target_uids = {e["user_id"] for e in entries}
        target_hashes = {e["email_sha256"] for e in entries if e["email_sha256"]}

        users = conn.execute("SELECT id, email FROM users").fetchall()
        purge_ids = {
            str(u["id"])
            for u in users
            if str(u["id"]) in target_uids or (_email_sha256(str(u["email"] or "")) in target_hashes)
        }
        with conn:
            for uid in purge_ids:
                conn.execute("DELETE FROM user_surveys WHERE user_id = ?", (uid,))
                conn.execute("DELETE FROM user_presence WHERE user_id = ?", (uid,))
                conn.execute("DELETE FROM user_blocks WHERE blocker_id = ? OR blocked_id = ?", (uid, uid))
                conn.execute("DELETE FROM user_mutes WHERE muter_id = ? OR muted_id = ?", (uid, uid))
                conn.execute("DELETE FROM user_timezones WHERE user_id = ?", (uid,))
                conn.execute("DELETE FROM call_signals WHERE from_user_id = ? OR to_user_id = ?", (uid, uid))
                conn.execute("DELETE FROM call_locks WHERE user_id = ? OR peer_user_id = ?", (uid, uid))
                conn.execute("DELETE FROM users WHERE id = ?", (uid,))
            for entry in entries:
                conn.execute(
                    """
                    INSERT INTO deleted_account_tombstones (user_id, email_sha256, deleted_at, reason, actor, replayed_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT(user_id) DO UPDATE SET
                        email_sha256 = excluded.email_sha256,
                        reason = excluded.reason,
                        actor = excluded.actor,
                        replayed_at = excluded.replayed_at
                    """,
                    (
                        entry["user_id"],
                        entry["email_sha256"],
                        entry["deleted_at"],
                        entry["reason"],
                        entry["actor"],
                        now_iso,
                    ),
                )
        return {
            "ok": True,
            "backend": "sqlite",
            "replayed_tombstones": len(entries),
            "purged_users": len(purge_ids),
            "replayed_at": now_iso,
        }
    finally:
        conn.close()


def replay_tombstones_postgres(
    dsn: str,
    *,
    external_ledger: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Replay account tombstones against a restored PostgreSQL database (idempotent)."""
    import psycopg
    from psycopg.rows import dict_row

    now_iso = datetime.now(UTC).isoformat()
    conninfo = build_effective_database_url(dsn, os.environ)
    with psycopg.connect(conninfo, row_factory=dict_row) as conn:
        with conn.transaction():
            db_rows = conn.execute(
                "SELECT user_id, email_sha256, deleted_at::text AS deleted_at, reason, actor "
                "FROM public.deleted_account_tombstones"
            ).fetchall()
            entries = _merge_tombstones([dict(r) for r in db_rows], list(external_ledger or ()))
            target_uids = {e["user_id"] for e in entries}
            target_hashes = {e["email_sha256"] for e in entries if e["email_sha256"]}

            users = conn.execute("SELECT id, email FROM public.users").fetchall()
            purge_ids = {
                str(u["id"])
                for u in users
                if str(u["id"]) in target_uids or (_email_sha256(str(u.get("email") or "")) in target_hashes)
            }
            for uid in purge_ids:
                conn.execute("DELETE FROM public.user_surveys WHERE user_id = %s", (uid,))
                conn.execute("DELETE FROM public.user_presence WHERE user_id = %s", (uid,))
                conn.execute("DELETE FROM public.user_blocks WHERE blocker_id = %s OR blocked_id = %s", (uid, uid))
                conn.execute("DELETE FROM public.user_mutes WHERE muter_id = %s OR muted_id = %s", (uid, uid))
                conn.execute("DELETE FROM public.user_timezones WHERE user_id = %s", (uid,))
                conn.execute("DELETE FROM public.call_signals WHERE from_user_id = %s OR to_user_id = %s", (uid, uid))
                conn.execute("DELETE FROM public.call_locks WHERE user_id = %s OR peer_user_id = %s", (uid, uid))
                conn.execute("DELETE FROM public.users WHERE id = %s", (uid,))
            for entry in entries:
                conn.execute(
                    """
                    INSERT INTO public.deleted_account_tombstones (
                        user_id, email_sha256, deleted_at, reason, actor, replayed_at
                    ) VALUES (%s, %s, %s::timestamptz, %s, %s, %s::timestamptz)
                    ON CONFLICT (user_id) DO UPDATE SET
                        email_sha256 = EXCLUDED.email_sha256,
                        reason = EXCLUDED.reason,
                        actor = EXCLUDED.actor,
                        replayed_at = EXCLUDED.replayed_at
                    """,
                    (
                        entry["user_id"],
                        entry["email_sha256"],
                        entry["deleted_at"],
                        entry["reason"],
                        entry["actor"],
                        now_iso,
                    ),
                )
    return {
        "ok": True,
        "backend": "postgres",
        "replayed_tombstones": len(entries),
        "purged_users": len(purge_ids),
        "replayed_at": now_iso,
    }


def export_tombstones_postgres(dsn: str) -> list[dict[str, Any]]:
    """Export PII-free account tombstones from PostgreSQL for external backup ledger archival."""
    import psycopg
    from psycopg.rows import dict_row

    conninfo = build_effective_database_url(dsn, os.environ)
    with psycopg.connect(conninfo, row_factory=dict_row) as conn:
        exists = conn.execute("SELECT to_regclass('public.deleted_account_tombstones') IS NOT NULL AS ok").fetchone()
        if not exists or not exists["ok"]:
            return []
        rows = conn.execute(
            "SELECT user_id, email_sha256, deleted_at::text AS deleted_at, reason, actor "
            "FROM public.deleted_account_tombstones ORDER BY deleted_at DESC"
        ).fetchall()
        return [dict(r) for r in rows]


def main() -> int:
    parser = argparse.ArgumentParser(description="Replay UU PDP deleted account tombstones after DB restore.")
    parser.add_argument("--dsn", default="", help="Target PostgreSQL DSN")
    parser.add_argument("--sqlite-path", default="", help="Target SQLite path (for local/CI verification)")
    parser.add_argument("--ledger-json", default="", help="Optional external JSON tombstone ledger file")
    parser.add_argument("--export-ledger", default="", help="Export Postgres tombstones to JSON and exit")
    args = parser.parse_args()

    if args.export_ledger:
        dsn = (args.dsn or os.environ.get("DATABASE_URL") or "").strip()
        if not dsn:
            raise SystemExit("Missing --dsn or DATABASE_URL for --export-ledger.")
        rows = export_tombstones_postgres(dsn)
        out_path = Path(args.export_ledger)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps({"tombstones": rows}, indent=2), encoding="utf-8")
        print(json.dumps({"ok": True, "exported": len(rows), "path": str(out_path)}))
        return 0

    ext = _load_external_ledger(Path(args.ledger_json)) if args.ledger_json else []
    if args.sqlite_path:
        report = replay_tombstones_sqlite(Path(args.sqlite_path), external_ledger=ext)
    else:
        dsn = (args.dsn or os.environ.get("DATABASE_URL") or "").strip()
        if not dsn:
            raise SystemExit("Provide --dsn or --sqlite-path.")
        report = replay_tombstones_postgres(dsn, external_ledger=ext)
    print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
