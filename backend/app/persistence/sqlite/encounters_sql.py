"""SQLite persistence mixin for user encounters and event-scoped call blocks."""

from __future__ import annotations

from datetime import datetime, UTC
import sqlite3
from typing import Any


def _iso_now() -> str:
    return datetime.now(UTC).isoformat()


class SqliteEncountersMixin:
    """SQLite mixin preserving Postgres parity for user_encounters and event_call_blocks."""

    _run: Any

    def load_event_call_blocks(self) -> list[tuple[str, str, str]]:
        return list(
            self._run(
                "event_call_blocks read",
                lambda c: [
                    (str(r[0]), str(r[1]), str(r[2]))
                    for r in c.execute("SELECT blocker_id, blocked_id, event_id FROM event_call_blocks").fetchall()
                ],
            )
        )

    def upsert_event_call_block(self, blocker_id: str, blocked_id: str, event_id: str) -> None:
        def _w(c: sqlite3.Connection) -> None:
            with c:
                c.execute(
                    "INSERT INTO event_call_blocks (blocker_id, blocked_id, event_id, created_at) "
                    "VALUES (?, ?, ?, ?) ON CONFLICT(blocker_id, blocked_id, event_id) DO NOTHING",
                    (blocker_id, blocked_id, event_id, _iso_now()),
                )

        self._run("event_call_blocks write", _w)

    def delete_event_call_block(self, blocker_id: str, blocked_id: str, event_id: str) -> None:
        def _d(c: sqlite3.Connection) -> None:
            with c:
                c.execute(
                    "DELETE FROM event_call_blocks WHERE blocker_id = ? AND blocked_id = ? AND event_id = ?",
                    (blocker_id, blocked_id, event_id),
                )

        self._run("event_call_blocks delete", _d)

    def load_user_encounters(self) -> list[dict[str, Any]]:
        return list(
            self._run(
                "user_encounters read",
                lambda c: [
                    {
                        "viewer_id": str(r[0]),
                        "target_id": str(r[1]),
                        "last_event_id": str(r[2]) if r[2] is not None else None,
                        "source": str(r[3] or "profile_view"),
                        "encountered_at": str(r[4] or ""),
                    }
                    for r in c.execute(
                        "SELECT viewer_id, target_id, last_event_id, source, encountered_at "
                        "FROM user_encounters ORDER BY encountered_at DESC"
                    ).fetchall()
                ],
            )
        )

    def upsert_user_encounter(
        self,
        viewer_id: str,
        target_id: str,
        *,
        event_id: str | None = None,
        source: str = "profile_view",
        encountered_at: str | None = None,
    ) -> dict[str, Any]:
        stamp = encountered_at or _iso_now()

        def _w(c: sqlite3.Connection) -> None:
            with c:
                c.execute(
                    "INSERT INTO user_encounters (viewer_id, target_id, last_event_id, source, encountered_at) "
                    "VALUES (?, ?, ?, ?, ?) ON CONFLICT(viewer_id, target_id) DO UPDATE SET "
                    "last_event_id = COALESCE(excluded.last_event_id, user_encounters.last_event_id), "
                    "source = excluded.source, encountered_at = excluded.encountered_at",
                    (viewer_id, target_id, event_id, source, stamp),
                )

        self._run("user_encounters write", _w)
        return {
            "viewer_id": viewer_id,
            "target_id": target_id,
            "last_event_id": event_id,
            "source": source,
            "encountered_at": stamp,
        }
