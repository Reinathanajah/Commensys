"""CLI utility to audit (--dry-run) and purge staging demo data before production cutover."""

from __future__ import annotations

import argparse
import json
import sqlite3
import sys
from datetime import datetime, UTC
from pathlib import Path
from typing import Any
from collections.abc import Mapping

_REPO_ROOT = Path(__file__).resolve().parents[3]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from backend.app.config import get_settings  # noqa: E402
from backend.app.incident_workflow import STATUS_CANCELLED, audit_entry  # noqa: E402
from backend.app.media.storage import delete_media_from_stores  # noqa: E402
from backend.app.persistence.storage import SQLiteStateStore  # noqa: E402

_DEMO_TICKET_IDS = frozenset({"DM01PURGWA", "DM02STATWA", "DM03TRIAWA", "LAI1904HE"})
_DEMO_REPORT_IDS = frozenset({"WARI482910", "DIWB806868", "RA-DEMO01WA", "RA-DEMO02WA"})
_DEMO_USER_IDS = frozenset(
    {
        "usr_rep_target_riko",
        "usr_rep_target_dina",
        "usr_reinathan_ezkhiel",
        "usr_vol_nadia_kusuma",
        "usr_vol_bima_pratama",
        "usr_vol_tari_wulandari",
        "usr_vol_rafiandra_putra",
        "usr_seed_vol_a",
        "usr_demo_showcase_purge",
        "usr_demo_showcase_stat",
        "usr_demo_showcase_tria",
        "usr_wahibjosh",
        "usr_vol_ahmad",
    }
)
_DEMO_USERNAMES = frozenset({"wahibjosh", "vol-ahmad"})


def _is_demo_user(
    user: Mapping[str, Any],
    *,
    env_demo_ids: frozenset[str] | set[str] = frozenset(),
    env_demo_names: frozenset[str] | set[str] = frozenset(),
) -> bool:
    uid, uname = str(user.get("id") or ""), str(user.get("username") or "").lower()
    if str(user.get("role") or "").lower() == "admin":
        return False
    return (
        bool(user.get("is_dummy"))
        or uid.startswith(("usr_seed_", "usr_demo_showcase_"))
        or uid in _DEMO_USER_IDS
        or uid in env_demo_ids
        or uname in _DEMO_USERNAMES
        or uname in env_demo_names
    )


def _is_demo_ticket(ticket: Mapping[str, Any], demo_uids: set[str]) -> bool:
    tid, rep_ref = str(ticket.get("id") or ""), str(ticket.get("reporter_ref") or "")
    return (
        tid in _DEMO_TICKET_IDS
        or bool(ticket.get("is_demo_seed"))
        or rep_ref.startswith("usr_seed_")
        or rep_ref in demo_uids
    )


def _cleanup_ticket_media(tickets: list[Mapping[str, Any]], *, media_dir: Path, blob_store: Any) -> int:
    cleaned = 0
    for t in tickets:
        urls = [
            str(u)
            for u in (t.get("photo_url"), t.get("video_url"), t.get("voice_url"))
            if isinstance(u, str) and u.strip()
        ]
        urls.extend(
            str(m["url"])
            for m in (t.get("media_items") or ())
            if isinstance(m, Mapping) and isinstance(m.get("url"), str) and m["url"].strip()
        )
        for url in dict.fromkeys(urls):
            delete_media_from_stores(url, media_dir=media_dir, blob_store=blob_store)
            cleaned += 1
    return cleaned


def _table_targets(demo_uids: set[str], demo_rids: set[str]) -> tuple[tuple[str, str, str, set[str]], ...]:
    return (
        ("user_surveys", "user_id", "surveys_deleted", demo_uids),
        ("user_presence", "user_id", "presence_deleted", demo_uids),
        ("reported_accounts", "id", "reported_accounts_deleted", demo_rids),
        ("users", "id", "users_deleted", demo_uids),
    )


def _purge_sqlite_rows(
    sqlite_path: Path, demo_uids: set[str], demo_tids: set[str], demo_rids: set[str]
) -> dict[str, int]:
    conn = sqlite3.connect(sqlite_path)
    counts = {
        "users_deleted": 0,
        "surveys_deleted": 0,
        "presence_deleted": 0,
        "incidents_deleted": 0,
        "reported_accounts_deleted": 0,
    }
    try:
        for tbl, col, key, ids in _table_targets(demo_uids, demo_rids):
            if ids:
                ph = ",".join("?" for _ in ids)
                del_sql = f"DELETE FROM {tbl} WHERE {col} IN ({ph})"  # nosec B608  # noqa: S608
                counts[key] += max(0, conn.execute(del_sql, tuple(sorted(ids))).rowcount)
        if demo_tids:
            ph, t_arg = ",".join("?" for _ in demo_tids), tuple(sorted(demo_tids))
            del_idemp_sql = f"DELETE FROM sos_idempotency WHERE ticket_id IN ({ph})"  # nosec B608  # noqa: S608
            del_inc_sql = f"DELETE FROM incidents WHERE id IN ({ph})"  # nosec B608  # noqa: S608
            conn.execute(del_idemp_sql, t_arg)
            counts["incidents_deleted"] = max(0, conn.execute(del_inc_sql, t_arg).rowcount)
        conn.commit()
    finally:
        conn.close()
    return counts


def _purge_postgres_rows(
    store: Any, demo_uids: set[str], demo_tickets: list[dict[str, Any]], demo_rids: set[str]
) -> dict[str, int]:
    counts = {
        "users_deleted": 0,
        "surveys_deleted": 0,
        "presence_deleted": 0,
        "incidents_deleted": 0,
        "incidents_tombstoned": 0,
        "reported_accounts_deleted": 0,
    }
    demo_tids = sorted({str(t["id"]) for t in demo_tickets})
    with store._connection() as conn, conn.transaction():
        for tbl, col, key, ids in _table_targets(demo_uids, demo_rids):
            if ids:
                del_pg_sql = f"DELETE FROM public.{tbl} WHERE {col} = ANY(%s)"  # nosec B608  # noqa: S608
                counts[key] += max(0, conn.execute(del_pg_sql, (sorted(ids),)).rowcount or 0)
        if demo_tids:
            conn.execute(
                "DELETE FROM public.notification_deliveries WHERE offer_id IN (SELECT id FROM public.assignment_offers WHERE incident_id = ANY(%s))",
                (demo_tids,),
            )
            conn.execute("DELETE FROM public.assignment_offers WHERE incident_id = ANY(%s)", (demo_tids,))
            conn.execute("DELETE FROM public.sos_idempotency WHERE ticket_id = ANY(%s)", (demo_tids,))
            refs = {
                str(r["incident_id"] if isinstance(r, Mapping) else r[0])
                for r in conn.execute(
                    "SELECT DISTINCT incident_id FROM public.audit_log WHERE incident_id = ANY(%s)", (demo_tids,)
                ).fetchall()
            }
            if deletable := [tid for tid in demo_tids if tid not in refs]:
                counts["incidents_deleted"] += max(
                    0, conn.execute("DELETE FROM public.incidents WHERE id = ANY(%s)", (deletable,)).rowcount or 0
                )
            now = datetime.now(UTC).isoformat()
            for t in (t for t in demo_tickets if str(t["id"]) in refs):
                copy = {
                    **t,
                    "status": STATUS_CANCELLED,
                    "accepted_by": None,
                    "accepted_volunteer_ids": [],
                    "purged_by_admin": True,
                    "purged_by_reporter": True,
                    "purged_at": now,
                    "purged_actor": "system:demo_purge",
                }
                store.commit_change(
                    str(t["id"]),
                    copy,
                    audit_entry(str(t["id"]), "system:demo_purge", "purge", detail={"reason": "staging_demo_purge"}),
                )
                counts["incidents_tombstoned"] += 1
    return counts


def run_demo_purge(
    store: Any, *, apply: bool = False, sqlite_path: Path | None = None, media_dir: Path | None = None
) -> dict[str, Any]:
    """Audit or purge staging/demo users, tickets, media, and moderation rows in SQLite or PostgreSQL."""
    cfg = get_settings()
    env_ids = {s.strip() for s in (cfg.seed_reporter_id, cfg.seed_volunteer_id) if s and s.strip()}
    env_names = {
        s.strip().lower() for s in (cfg.seed_reporter_username, cfg.seed_volunteer_username) if s and s.strip()
    }
    demo_uids = {
        str(u["id"]) for u in store.load_users() if _is_demo_user(u, env_demo_ids=env_ids, env_demo_names=env_names)
    }
    incidents, _, _ = store.load()
    demo_tickets = [dict(t) for t in incidents.values() if _is_demo_ticket(t, demo_uids)]
    demo_tids = {str(t["id"]) for t in demo_tickets}
    reports = store.load_reported_accounts() if hasattr(store, "load_reported_accounts") else []
    demo_rids = {
        str(r["id"])
        for r in reports
        if str(r.get("id") or "") in _DEMO_REPORT_IDS
        or str(r.get("reporter_user_id") or "") in demo_uids
        or str(r.get("target_user_id") or "") in demo_uids
    }
    summary: dict[str, Any] = {
        "apply": apply,
        "planned": {"users": len(demo_uids), "incidents": len(demo_tids), "reported_accounts": len(demo_rids)},
    }
    if not apply:
        return summary
    summary["media_cleaned"] = _cleanup_ticket_media(
        demo_tickets, media_dir=media_dir or cfg.resolved_media_dir, blob_store=store
    )
    res = (
        _purge_sqlite_rows(sqlite_path, demo_uids, demo_tids, demo_rids)
        if sqlite_path is not None
        else _purge_postgres_rows(store, demo_uids, demo_tickets, demo_rids)
    )
    summary["purged"] = res
    if hasattr(store, "append_security_audit"):
        store.append_security_audit(
            {
                "incident_id": "SYSTEM-DEMO-PURGE",
                "actor": "system:demo_purge",
                "action": "system:demo_purge",
                "model_version": None,
                "at": datetime.now(UTC).isoformat(),
                "detail": res,
                "surface": "ops_cli",
                "ip": "127.0.0.1",
                "fingerprint": None,
                "prev_hash": "",
                "entry_hash": "",
            }
        )
    return summary


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Audit or purge staging demo users, tickets, and moderation reports.")
    parser.add_argument(
        "--apply", action="store_true", help="Execute purge mutations (default is read-only --dry-run)."
    )
    parser.add_argument("--sqlite-path", default="", help="Optional explicit SQLite state file path.")
    args, cfg = parser.parse_args(argv), get_settings()
    if not args.sqlite_path and cfg.resolved_state_backend == "postgres":
        from backend.app.persistence.db import Database
        from backend.app.persistence.postgres_store import PostgresStateStore

        db = Database(cfg)
        db.open()
        store = PostgresStateStore(cfg.app_database_url(), database=db)
        try:
            report = run_demo_purge(store, apply=args.apply)
        finally:
            store.close()
            db.close()
    else:
        sq_path = Path(args.sqlite_path or cfg.state_path or (_REPO_ROOT / ".local" / "commencys-state.sqlite3"))
        store = SQLiteStateStore(sq_path)
        try:
            report = run_demo_purge(store, apply=args.apply, sqlite_path=sq_path)
        finally:
            store.close()
    print(json.dumps(report, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
