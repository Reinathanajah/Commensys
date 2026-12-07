"""Query audit fleksibel dan ekspor CSV/JSONL anti formula-injection (Bagian 8)."""

from __future__ import annotations

import csv
import io
import json
from datetime import datetime
from typing import Any
from collections.abc import Iterable, Mapping

from .hash_chain import list_combined_audit, verify_security_chain

_CSV_FORMULA_PREFIXES = ("=", "+", "-", "@", "\t", "\r")
_CSV_COLUMNS = (
    "seq",
    "at",
    "incident_id",
    "device_id",
    "actor",
    "action",
    "surface",
    "ip",
    "model_version",
    "detail",
    "entry_hash",
)
_ACTOR_ALIASES = {
    "operator": ("admin", "usr_adm", "operator"),
    "sistem": ("system", "laya", "dbscan", "cron"),
    "security": ("admin_remote", "security", "admin_cli", "guard"),
    "pelapor": ("reporter", "user", "citizen"),
}


def _parse_iso(ts: str | None) -> datetime | None:
    if not ts or not isinstance(ts, str):
        return None
    try:
        return datetime.fromisoformat(ts.strip().replace("Z", "+00:00"))
    except ValueError:
        return None


def _matches_actor_filter(row: Mapping[str, Any], actor_query: str) -> bool:
    needle = actor_query.strip().lower()
    hay = f"{row.get('actor') or ''} {row.get('surface') or ''}".lower()
    if needle in hay:
        return True
    aliases = _ACTOR_ALIASES.get(needle)
    return any(tok in hay for tok in aliases) if aliases else False


def _matches_filters(
    row: Mapping[str, Any],
    *,
    incident_id: str | None,
    actor: str | None,
    action: str | None,
    surface: str | None,
    source: str | None,
    since_dt: datetime | None,
    until_dt: datetime | None,
    query_lower: str | None,
) -> bool:
    if incident_id and row.get("incident_id") != incident_id:
        return False
    if source:
        src = source.strip().lower()
        is_sec = row.get("incident_id") == "SYSTEM-ADMIN" or (
            row.get("surface") and row.get("surface") != "incident_pipeline"
        )
        if (src == "cad" and is_sec) or (src == "security" and not is_sec):
            return False
    if actor and not _matches_actor_filter(row, actor):
        return False
    if action and str(row.get("action") or "").lower() != action.strip().lower():
        return False
    if surface and str(row.get("surface") or "").lower() != surface.strip().lower():
        return False
    if since_dt or until_dt:
        row_dt = _parse_iso(str(row.get("at") or ""))
        if row_dt is not None and ((since_dt and row_dt < since_dt) or (until_dt and row_dt > until_dt)):
            return False
    if query_lower:
        detail_txt = json.dumps(row.get("detail") or {}, ensure_ascii=False, default=str)
        haystack = f"{row.get('incident_id') or ''} {row.get('device_id') or ''} {row.get('actor') or ''} {row.get('action') or ''} {row.get('surface') or ''} {detail_txt}".lower()
        if query_lower not in haystack:
            return False
    return True


def query_audit_logs(
    incident_audit_log: Iterable[Mapping[str, Any]],
    *,
    incident_id: str | None = None,
    actor: str | None = None,
    action: str | None = None,
    surface: str | None = None,
    source: str | None = None,
    q: str | None = None,
    since: str | None = None,
    until: str | None = None,
    limit: int = 100,
    offset: int = 0,
    max_limit: int = 500,
) -> dict[str, Any]:
    """Menyaring dan memaginasi log audit gabungan beserta status rantai hash."""
    rows = list_combined_audit(incident_audit_log)
    since_dt, until_dt = _parse_iso(since), _parse_iso(until)
    query_lower = q.strip().lower() if isinstance(q, str) and q.strip() else None
    filtered = [
        r
        for r in rows
        if _matches_filters(
            r,
            incident_id=incident_id,
            actor=actor,
            action=action,
            surface=surface,
            source=source,
            since_dt=since_dt,
            until_dt=until_dt,
            query_lower=query_lower,
        )
    ]
    safe_limit = max(1, min(int(limit), int(max_limit)))
    safe_offset = max(0, int(offset))
    return {
        "total": len(filtered),
        "limit": safe_limit,
        "offset": safe_offset,
        "chain_valid": verify_security_chain(),
        "items": filtered[safe_offset : safe_offset + safe_limit],
    }


def sanitize_csv_cell(value: Any) -> str:
    """Menetralkan karakter awal berbahaya agar sel CSV aman dari formula injection."""
    text = "" if value is None else str(value)
    return f"'{text}" if text and text[0] in _CSV_FORMULA_PREFIXES else text


def export_audit_logs(
    items: Iterable[Mapping[str, Any]], *, fmt: str = "json", meta: Mapping[str, Any] | None = None
) -> tuple[str, str, str]:
    """Mengekspor log aktivitas ke format CSV, JSONL, atau JSON katalog terstruktur."""
    normalized = fmt.strip().lower()
    rows = [dict(item) for item in items]
    if normalized == "jsonl":
        body = "\n".join(json.dumps(row, ensure_ascii=False, default=str) for row in rows)
        return body, "application/x-ndjson; charset=utf-8", "commencys-audit.jsonl"
    if normalized == "csv":
        buf = io.StringIO()
        writer = csv.writer(buf)
        writer.writerow(_CSV_COLUMNS)
        for row in rows:
            detail_text = json.dumps(row.get("detail") or {}, ensure_ascii=False, default=str)
            writer.writerow(
                [sanitize_csv_cell(row.get(col) if col != "detail" else detail_text) for col in _CSV_COLUMNS]
            )
        return buf.getvalue(), "text/csv; charset=utf-8", "commencys-audit.csv"
    m = dict(meta or {})
    payload: Any = (
        rows
        if meta is None
        else {
            "exported_at": m.get("exported_at"),
            "retention_days": m.get("retention_days", 7),
            "total": len(rows),
            "chain_valid": m.get("chain_valid"),
            "archive_catalog": m.get("archive_catalog") or {},
            "items": rows,
        }
    )
    return (
        json.dumps(payload, ensure_ascii=False, indent=2, default=str),
        "application/json; charset=utf-8",
        "commencys-audit.json",
    )
