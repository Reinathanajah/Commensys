"""Automatic 7-day Log Activity archival, JSON dump cataloging, and Cloudflare R2 sync."""

from __future__ import annotations

from datetime import datetime, timedelta, UTC
import hashlib
import json
import logging
from pathlib import Path
import re
import threading
from typing import Any
from collections.abc import Iterable, Mapping

import httpx

from .hash_chain import list_combined_audit

_LOGGER = logging.getLogger("commencys.audit.archiver")
_ARCHIVE_LOCK = threading.Lock()
_SAFE_ARCHIVE_ID_RE = re.compile(r"^[a-zA-Z0-9_.-]+$")
_CATALOG_FILENAME = "catalog.json"
_R2_SYNC_ERRORS = (httpx.HTTPError, OSError, TimeoutError, RuntimeError, ValueError, TypeError)
_CATALOG_KEY = "audit_archive/catalog.json"


def _archive_dump_key(archive_id: str) -> str:
    return f"audit_archive/{archive_id}.json"


def r2_put_json(object_key: str, payload: Mapping[str, Any], settings: Any) -> bool:
    if settings is None or not getattr(settings, "is_r2_configured", False):
        return False
    try:
        from backend.app.media import r2_adapter

        raw = json.dumps(payload, ensure_ascii=False, indent=2, default=str).encode("utf-8")
        resp = r2_adapter._signed_request(
            "PUT", object_key, payload=raw, content_type="application/json", settings=settings
        )
        return resp.status_code in {200, 201, 204}
    except _R2_SYNC_ERRORS as exc:
        _LOGGER.warning("Audit archive R2 PUT failed (%s): %s", object_key, type(exc).__name__)
        return False


def r2_get_json(object_key: str, settings: Any) -> dict[str, Any] | None:
    if settings is None or not getattr(settings, "is_r2_configured", False):
        return None
    try:
        from backend.app.media import r2_adapter

        resp = r2_adapter._signed_request("GET", object_key, settings=settings)
        if resp.status_code != 200:
            return None
        parsed = json.loads(resp.content.decode("utf-8"))
        return parsed if isinstance(parsed, dict) else None
    except _R2_SYNC_ERRORS as exc:
        _LOGGER.warning("Audit archive R2 GET failed (%s): %s", object_key, type(exc).__name__)
        return None


def sync_audit_archive_to_r2(
    archive_id: str, dump_payload: Mapping[str, Any], catalog: Mapping[str, Any], settings: Any
) -> tuple[str | None, bool]:
    dump_key = _archive_dump_key(archive_id)
    if not r2_put_json(dump_key, dump_payload, settings):
        return None, False
    cat_ok = r2_put_json(_CATALOG_KEY, catalog, settings)
    return dump_key, cat_ok


def load_catalog_from_r2(settings: Any) -> dict[str, Any] | None:
    data = r2_get_json(_CATALOG_KEY, settings)
    if isinstance(data, dict) and isinstance(data.get("catalog"), list):
        data.setdefault("archived_keys", [])
        return data
    return None


def load_dump_from_r2(archive_id: str, settings: Any) -> dict[str, Any] | None:
    return r2_get_json(_archive_dump_key(archive_id), settings)


def _effective_settings(settings: Any = None) -> Any:
    if settings is not None:
        return settings
    from backend.app.config import get_settings

    return get_settings()


def _should_skip_local_disk(cfg: Any) -> bool:
    return bool(
        cfg is not None
        and getattr(cfg, "is_r2_configured", False)
        and not str(getattr(cfg, "audit_archive_dir", "") or "").strip()
    )


def _parse_iso_utc(raw: Any) -> datetime | None:
    if not isinstance(raw, str) or not raw.strip():
        return None
    text = raw.strip()[:-1] + "+00:00" if raw.strip().endswith("Z") else raw.strip()
    try:
        dt = datetime.fromisoformat(text)
    except ValueError:
        return None
    return dt.replace(tzinfo=UTC) if dt.tzinfo is None else dt.astimezone(UTC)


def _entry_key(entry: Mapping[str, Any]) -> str:
    raw = "|".join(
        str(entry.get(k) or "") for k in ("seq", "at", "incident_id", "actor", "action", "surface", "entry_hash")
    )
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()[:24]


def _write_json_atomic(path: Path, payload: Mapping[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(payload, ensure_ascii=False, indent=2, default=str), encoding="utf-8")
    tmp.replace(path)


def load_audit_catalog(archive_dir: Path, *, settings: Any = None) -> dict[str, Any]:
    """Load Log Activity archive catalog index, preferring Cloudflare R2 in Cloud mode."""
    cfg = _effective_settings(settings)
    if _should_skip_local_disk(cfg) and (r2_cat := load_catalog_from_r2(cfg)) is not None:
        return r2_cat
    cat_path = archive_dir / _CATALOG_FILENAME
    if cat_path.is_file():
        try:
            data = json.loads(cat_path.read_text(encoding="utf-8"))
            if isinstance(data, dict) and isinstance(data.get("catalog"), list):
                data.setdefault("archived_keys", [])
                return data
        except (OSError, ValueError, TypeError) as exc:
            _LOGGER.warning("Audit archive catalog load fallback: %s", type(exc).__name__)
    if getattr(cfg, "is_r2_configured", False) and (r2_cat := load_catalog_from_r2(cfg)) is not None:
        return r2_cat
    return {"version": 1, "retention_days": 7, "archived_keys": [], "catalog": []}


def archive_expired_audit_logs(
    incident_audit_log: Iterable[Mapping[str, Any]],
    *,
    archive_dir: Path,
    retention_days: float = 7.0,
    now_dt: datetime | None = None,
    settings: Any = None,
) -> dict[str, Any]:
    """Inspect combined trace logs; archive unarchived entries >= retention_days to R2/catalog."""
    cfg = _effective_settings(settings)
    if float(retention_days) <= 0:
        cat = load_audit_catalog(archive_dir, settings=cfg)
        return {
            "checked": 0,
            "archived_count": 0,
            "catalog_batches": len(cat["catalog"]),
            "dump_file": None,
            "archive_id": None,
            "catalog": list(cat["catalog"]),
        }

    now = (now_dt or datetime.now(UTC)).astimezone(UTC)
    cutoff = now - timedelta(days=float(retention_days))
    rows = list_combined_audit(incident_audit_log)

    with _ARCHIVE_LOCK:
        catalog = load_audit_catalog(archive_dir, settings=cfg)
        seen_keys = {str(k) for k in catalog.get("archived_keys") or []}
        pending = [
            (_entry_key(r), dict(r))
            for r in rows
            if (dt := _parse_iso_utc(r.get("at"))) is not None and dt <= cutoff and _entry_key(r) not in seen_keys
        ]
        if not pending:
            return {
                "checked": len(rows),
                "archived_count": 0,
                "catalog_batches": len(catalog["catalog"]),
                "dump_file": None,
                "archive_id": None,
                "catalog": list(catalog["catalog"]),
            }

        entries = sorted((item for _, item in pending), key=lambda r: (str(r.get("at") or ""), int(r.get("seq") or 0)))
        entries_digest = hashlib.sha256(
            json.dumps(entries, sort_keys=True, ensure_ascii=False, default=str).encode("utf-8")
        ).hexdigest()
        archive_id = f"audit-archive-{now.strftime('%Y%m%dT%H%M%SZ')}-{entries_digest[:8]}"
        actions_summary: dict[str, int] = {}
        for item in entries:
            act = str(item.get("action") or "unknown")
            actions_summary[act] = actions_summary.get(act, 0) + 1
        dump_payload: dict[str, Any] = {
            "archive_id": archive_id,
            "catalog_version": 1,
            "retention_days": float(retention_days),
            "archived_at": now.isoformat().replace("+00:00", "Z"),
            "cutoff_at": cutoff.isoformat().replace("+00:00", "Z"),
            "window_start": entries[0].get("at"),
            "window_end": entries[-1].get("at"),
            "entry_count": len(entries),
            "actions_summary": actions_summary,
            "sha256": entries_digest,
            "entries": entries,
        }
        meta = {k: v for k, v in dump_payload.items() if k != "entries"}
        meta["filename"] = f"{archive_id}.json"
        catalog["retention_days"] = float(retention_days)
        catalog["catalog"].append(meta)
        seen_keys.update(k for k, _ in pending)
        catalog["archived_keys"] = sorted(seen_keys)
        r2_key, cat_synced = sync_audit_archive_to_r2(archive_id, dump_payload, catalog, cfg)
        if r2_key:
            meta["r2_object_key"] = r2_key
        dump_path = archive_dir / meta["filename"]
        if not (r2_key and cat_synced and _should_skip_local_disk(cfg)):
            _write_json_atomic(dump_path, dump_payload)
            _write_json_atomic(archive_dir / _CATALOG_FILENAME, catalog)
            dump_ref = str(dump_path)
        else:
            dump_ref = f"r2://{r2_key}"
        _LOGGER.info(
            "Audit archive JSON created: %s (%d entries >= %.1fd)", dump_ref, len(entries), float(retention_days)
        )
        return {
            "checked": len(rows),
            "archived_count": len(entries),
            "catalog_batches": len(catalog["catalog"]),
            "dump_file": dump_ref,
            "archive_id": archive_id,
            "catalog": list(catalog["catalog"]),
        }


def read_audit_archive_dump(archive_dir: Path, archive_id: str, *, settings: Any = None) -> dict[str, Any] | None:
    """Safely read one cataloged JSON audit dump by archive_id from disk or Cloudflare R2."""
    clean = str(archive_id or "").strip().removesuffix(".json")
    if not clean or "/" in clean or "\\" in clean or ".." in clean or not _SAFE_ARCHIVE_ID_RE.match(clean):
        return None
    target = (archive_dir / f"{clean}.json").resolve()
    if target.parent == archive_dir.resolve() and target.is_file():
        return json.loads(target.read_text(encoding="utf-8"))
    cfg = _effective_settings(settings)
    return load_dump_from_r2(clean, cfg) if getattr(cfg, "is_r2_configured", False) else None
