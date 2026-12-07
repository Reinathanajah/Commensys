"""CLI injector persisting Hendra sandbox event with 5 dummy volunteer participants into DB."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys

_REPO_ROOT = Path(__file__).resolve().parents[4]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from backend.app.cache import invalidate_hot_caches  # noqa: E402
from backend.app.config import get_settings  # noqa: E402
from backend.app.persistence.db import Database  # noqa: E402
from backend.app.persistence.storage import SQLiteStateStore  # noqa: E402
from dummy.backend.scripts.seeds.demo_reported_seed import ensure_demo_reported_accounts  # noqa: E402
from dummy.backend.scripts.seeds.demo_widget_seed import ensure_demo_widget_showcase_events  # noqa: E402
from dummy.backend.scripts.seeds.hendra_participants_seed import (  # noqa: E402
    HENDRA_EVENT_PARTICIPANTS,
    TARGET_EVENT_ID,
    ensure_hendra_event_participants,
)
from dummy.backend.scripts.seeds.nov_broadcast_seed import ensure_november_broadcast_seed  # noqa: E402

_DEFAULT_SQLITE = _REPO_ROOT / ".local" / "commencys-state.sqlite3"


def _run_with_store(store: object, *, ticket_id: str, dry_run: bool) -> dict[str, object]:
    if dry_run:
        return {
            "dry_run": True,
            "ticket_id": ticket_id,
            "participant_count": len(HENDRA_EVENT_PARTICIPANTS),
            "participant_emails": [p["email"] for p in HENDRA_EVENT_PARTICIPANTS],
        }
    ensure_november_broadcast_seed(store)
    ensure_demo_widget_showcase_events(store)
    ensure_demo_reported_accounts(store)
    result = ensure_hendra_event_participants(store, ticket_id=ticket_id)
    invalidate_hot_caches()
    return result


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Inject 5 sandbox volunteer participants into Hendra event.")
    parser.add_argument("--ticket-id", default=TARGET_EVENT_ID, help="Preferred sandbox incident ID.")
    parser.add_argument("--dry-run", action="store_true", help="Print target seed plan without mutating DB.")
    args = parser.parse_args(argv)

    settings = get_settings()
    if settings.is_production_env and not args.dry_run:
        raise SystemExit("Refusing to run demo seeder when APP_ENV=production.")
    sqlite_path = Path(settings.state_path) if settings.state_path else _DEFAULT_SQLITE
    if not args.dry_run:
        sq_store = SQLiteStateStore(sqlite_path)
        try:
            _run_with_store(sq_store, ticket_id=args.ticket_id, dry_run=False)
        finally:
            sq_store.close()
    if settings.resolved_state_backend == "postgres":
        from backend.app.persistence.postgres_store import PostgresStateStore

        database = Database(settings)
        database.open()
        store = PostgresStateStore(settings.app_database_url(), database=database)
        sq_mirror = SQLiteStateStore(sqlite_path)
        try:
            summary = _run_with_store(store, ticket_id=args.ticket_id, dry_run=args.dry_run)
            if not args.dry_run:
                from backend.app.incident_workflow import audit_entry

                t_pg, _, _ = store.load()
                t_sq, _, _ = sq_mirror.load()
                missing_in_sq = [t for tid, t in t_pg.items() if tid not in t_sq]
                if missing_in_sq:
                    sq_mirror.commit_batch(
                        missing_in_sq, audit_entry(str(missing_in_sq[0]["id"]), "system:cloud_mirror", "sync")
                    )
                for u in store.load_users():
                    sq_mirror.upsert_user(u)
                for s in store.load_user_surveys():
                    sq_mirror.upsert_user_survey(s)
                for p in store.load_presence():
                    sq_mirror.upsert_presence(p)
        finally:
            sq_mirror.close()
            store.close()
            database.close()
        print(json.dumps({"backend": "postgres+sqlite", **summary}, ensure_ascii=False))
        return 0

    store = SQLiteStateStore(sqlite_path)
    try:
        summary = _run_with_store(store, ticket_id=args.ticket_id, dry_run=args.dry_run)
    finally:
        store.close()
    print(json.dumps({"backend": "sqlite", **summary}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
