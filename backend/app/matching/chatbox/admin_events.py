"""Modular built-in Admin & Volunteer event chatbox message builders."""

from __future__ import annotations

from datetime import datetime, UTC
from typing import Any
from collections.abc import Callable, Mapping, MutableMapping

from .watermark_store import (
    build_sys_chat_message,
    compute_elapsed_seconds,
    format_elapsed_duration,
    format_local_timestamp,
    format_published_no_wib,
    resolve_published_iso,
)

_ID_CATEGORY_NAMES: dict[str, str] = {
    "facility": "Fasilitas",
    "fasilitas": "Fasilitas",
    "infrastructure": "Fasilitas",
    "medical": "Medis",
    "medis": "Medis",
    "fire": "Kebakaran",
    "kebakaran": "Kebakaran",
    "security": "Keamanan",
    "keamanan": "Keamanan",
    "traffic": "Kecelakaan",
    "accident": "Kecelakaan",
    "kecelakaan": "Kecelakaan",
    "sos": "Darurat",
    "emergency": "Darurat",
    "darurat": "Darurat",
    "other": "Lainnya",
    "lainnya": "Lainnya",
}


def format_app_category_name(raw_category: Any) -> str:
    clean = str(raw_category or "").strip()
    if not clean:
        return "Insiden"
    mapped = _ID_CATEGORY_NAMES.get(clean.lower())
    if mapped:
        return mapped
    return clean[0].upper() + clean[1:]


def build_recommended_chat_message(
    item: Mapping[str, Any],
    inc: Mapping[str, Any],
    tid: str,
    *,
    tz_offset_minutes: int = 420,
    now_utc: datetime | None = None,
) -> dict[str, Any]:
    """Build structured System notification for recommended/offered events without WIB timestamps."""
    created_at = str(item.get("created_at") or inc.get("created_at") or "").strip()
    pub_iso = resolve_published_iso(inc) or created_at
    eval_iso = (now_utc or datetime.now(UTC)).isoformat()
    pub_no_wib = format_published_no_wib(pub_iso, tz_offset_minutes=tz_offset_minutes)
    elapsed_s = compute_elapsed_seconds(pub_iso, eval_iso)
    elapsed_txt = format_elapsed_duration(elapsed_s)
    title = str(item.get("title") or inc.get("title") or "Laporan Insiden").strip() or "Laporan Insiden"
    last_process = str(inc.get("status") or item.get("status") or "broadcast").strip()
    raw_cat = str(item.get("category") or inc.get("category") or "other").strip()
    cat_display = format_app_category_name(raw_cat)
    triage = str(inc.get("urgency") or inc.get("ai_suggested_urgency") or item.get("urgency") or "P3").strip()
    raw_score = item.get("score")
    pct = max(0, min(100, int(round(float(raw_score if raw_score is not None else 0.0) * 100))))
    ts_label = format_local_timestamp(created_at or eval_iso, tz_offset_minutes=tz_offset_minutes)

    rec_meta = {
        "event_title": title,
        "published_at": pub_iso,
        "published_no_wib": pub_no_wib,
        "elapsed_seconds": elapsed_s,
        "elapsed_text": elapsed_txt,
        "last_process": last_process,
        "category": raw_cat,
        "category_label": cat_display,
        "triage": triage,
        "ai_suggested_urgency": inc.get("ai_suggested_urgency"),
        "match_percent": pct,
        "is_offered": bool(item.get("is_offered_to_me")),
    }
    text = (
        f"Recommended\nNama : {title}\nWaktu Terbit : {pub_no_wib}\n"
        f"Elapsed Time : {elapsed_txt}\nProses Terakhir : {last_process}\n{cat_display}\n{pct}%"
    )
    return build_sys_chat_message(
        f"sys:rec:{tid}",
        tid,
        text,
        created_at or eval_iso,
        ts_label,
        tz_offset_minutes=tz_offset_minutes,
        rec_meta=rec_meta,
    )


def record_admin_notification_event(
    ticket: MutableMapping[str, Any],
    *,
    kind: str,
    new_value: str,
    previous_value: str | None,
    previous_status: str,
    reason: str | None,
    actor_ref: str,
    acted_at: str,
) -> dict[str, Any]:
    """Append an immutable structured Admin action record onto ticket['admin_notifications']."""
    tid = str(ticket.get("id") or "").strip()
    existing = list(ticket.get("admin_notifications") or ())
    published_at = resolve_published_iso(ticket) or acted_at
    elapsed_s = compute_elapsed_seconds(published_at, acted_at)
    entry = {
        "id": f"sys:{kind}:{tid}:{len(existing) + 1}",
        "kind": kind,
        "incident_id": tid,
        "title": str(ticket.get("title") or "Laporan Insiden").strip(),
        "new_value": new_value,
        "previous_value": previous_value,
        "previous_status": previous_status,
        "published_at": published_at,
        "acted_at": acted_at,
        "elapsed_seconds": elapsed_s,
        "reason": (reason or "").strip() or "Penyesuaian operasional oleh operator Admin.",
        "actor": actor_ref,
    }
    existing.append(entry)
    ticket["admin_notifications"] = existing
    return entry


def build_admin_chatbox_messages(
    ticket: Mapping[str, Any],
    *,
    build_sys_fn: Callable[..., dict[str, Any]],
    format_wib_fn: Callable[..., str],
    tz_offset_minutes: int = 420,
) -> list[dict[str, Any]]:
    """Build built-in System messages with rich admin_meta for purge, status adjust, and triage updates."""
    tid = str(ticket.get("id") or "").strip()
    title = str(ticket.get("title") or "Laporan Insiden").strip()
    events = list(ticket.get("admin_notifications") or ())
    if ticket.get("purged_by_admin") and not any(e.get("kind") == "admin_event_purged" for e in events):
        acted_at = str(ticket.get("purged_at") or ticket.get("cancelled_at") or ticket.get("created_at") or "")
        pub_at = resolve_published_iso(ticket) or acted_at
        events.append(
            {
                "id": f"sys:admin_event_purged:{tid}:1",
                "kind": "admin_event_purged",
                "incident_id": tid,
                "title": title,
                "new_value": "cancelled",
                "previous_value": ticket.get("purged_previous_status") or "broadcast",
                "previous_status": str(ticket.get("purged_previous_status") or "broadcast"),
                "published_at": pub_at,
                "acted_at": acted_at,
                "elapsed_seconds": compute_elapsed_seconds(pub_at, acted_at),
                "reason": str(ticket.get("purged_reason") or "Dihapus oleh operator Admin."),
            }
        )

    current_status = str(ticket.get("status") or "").strip()
    terminal_statuses = {"resolved", "closed", "finished", "done", "cancelled", "canceled", "purged"}
    ticket_is_terminal = bool(ticket.get("purged_by_admin")) or current_status.lower() in terminal_statuses
    now_iso = datetime.now(UTC).isoformat()

    out: list[dict[str, Any]] = []
    for ev in events:
        kind = str(ev.get("kind") or "")
        msg_id = str(ev.get("id") or f"sys:{kind}:{tid}")
        acted_at = str(ev.get("acted_at") or ticket.get("created_at") or "")
        pub_at = str(ev.get("published_at") or acted_at)
        base_elapsed = int(
            ev.get("elapsed_seconds")
            if ev.get("elapsed_seconds") is not None
            else compute_elapsed_seconds(pub_at, acted_at)
        )
        ev_terminal = ticket_is_terminal or kind == "admin_event_purged"
        elapsed_s = base_elapsed if ev_terminal else max(base_elapsed, compute_elapsed_seconds(pub_at, now_iso))
        ev_title = str(ev.get("title") or title)
        reason = str(ev.get("reason") or "Penyesuaian operasional oleh operator Admin.")
        new_val = str(ev.get("new_value") or "")
        prev_status = str(ev.get("previous_status") or "broadcast")
        effective_status = current_status or (new_val if kind == "admin_status_adjusted" else prev_status)
        pub_no_wib = format_published_no_wib(pub_at, tz_offset_minutes=tz_offset_minutes)
        elapsed_txt = format_elapsed_duration(elapsed_s)
        lead = (
            "Sistem membatalkan Event anda :"
            if kind == "admin_event_purged"
            else f"Sistem telah mengubah Event anda yang bernama {ev_title} menjadi {new_val}"
            if kind == "admin_status_adjusted"
            else f"Sistem telah mengubah Triase Event anda bernama {ev_title} menjadi {new_val}"
        )
        body_text = f"{lead}\nWaktu Terbit : {pub_no_wib}\nElapsed Time : {elapsed_txt}\nProses Terakhir : {prev_status}\nAlasan : {reason}"
        try:
            ts_val = format_wib_fn(acted_at, tz_offset_minutes)
        except TypeError:
            ts_val = format_wib_fn(acted_at)
        try:
            msg = build_sys_fn(msg_id, tid, body_text, acted_at, ts_val, tz_offset_minutes=tz_offset_minutes)
        except TypeError:
            msg = build_sys_fn(msg_id, tid, body_text, acted_at, ts_val)
        msg["admin_meta"] = {
            "kind": kind,
            "event_title": ev_title,
            "new_value": new_val,
            "previous_value": ev.get("previous_value"),
            "previous_status": prev_status,
            "current_status": effective_status,
            "published_at": pub_at,
            "published_no_wib": pub_no_wib,
            "acted_at": acted_at,
            "elapsed_seconds": elapsed_s,
            "elapsed_text": elapsed_txt,
            "reason": reason,
        }
        out.append(msg)
    return out
