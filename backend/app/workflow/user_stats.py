"""Per-user 12-month & current-month community incident statistics."""

from __future__ import annotations

import calendar
from collections.abc import Iterable, Mapping
from datetime import datetime, timedelta, timezone, UTC
from typing import Any

from .calendar_history import (
    DEFAULT_TZ_OFFSET_MINUTES,
    MAX_CALENDAR_HISTORY_DAYS,
    _resolve_volunteer_timestamp,
    extract_user_calendar_history,
    parse_calendar_iso,
)

_ID_SHORT_MONTHS = ("Jan", "Feb", "Mar", "Apr", "Mei", "Jun", "Jul", "Agu", "Sep", "Okt", "Nov", "Des")
_ID_FULL_MONTHS = (
    "Januari",
    "Februari",
    "Maret",
    "April",
    "Mei",
    "Juni",
    "Juli",
    "Agustus",
    "September",
    "Oktober",
    "November",
    "Desember",
)


def _rolling_12_month_keys(wib_now: datetime) -> list[tuple[str, str, str]]:
    out: list[tuple[str, str, str]] = []
    for offset in range(11, -1, -1):
        yr, m0 = divmod((wib_now.year * 12 + (wib_now.month - 1)) - offset, 12)
        out.append((f"{yr:04d}-{m0 + 1:02d}", _ID_SHORT_MONTHS[m0], f"{_ID_SHORT_MONTHS[m0]} {yr:04d}"))
    return out


def _safe_pct(num: int, den: int) -> int:
    return int(round((num / den) * 100)) if den > 0 else 0


def _build_current_month_breakdown(
    tickets: Iterable[Mapping[str, Any]],
    *,
    wib_now: datetime,
    tz: timezone,
    upper_utc: datetime,
) -> tuple[list[dict[str, Any]], int, str, str]:
    days_in_month = calendar.monthrange(wib_now.year, wib_now.month)[1]
    short_m, full_m = _ID_SHORT_MONTHS[wib_now.month - 1], _ID_FULL_MONTHS[wib_now.month - 1]
    month_key = f"{wib_now.year:04d}-{wib_now.month:02d}"
    counts = [0] * days_in_month
    for ticket in tickets:
        created_utc = parse_calendar_iso(ticket.get("created_at"))
        if created_utc is None or created_utc > upper_utc:
            continue
        shifted = created_utc.astimezone(tz)
        if shifted.year == wib_now.year and shifted.month == wib_now.month:
            counts[shifted.day - 1] += 1
    days = [
        {
            "day": day,
            "date_key": f"{month_key}-{day:02d}",
            "label": f"{day} {short_m} {wib_now.year:04d}",
            "count": counts[day - 1],
        }
        for day in range(1, days_in_month + 1)
    ]
    return days, sum(counts), month_key, f"{full_m} {wib_now.year:04d}"


def build_user_monthly_stats(
    tickets: Iterable[Mapping[str, Any]],
    actor_user: Mapping[str, Any],
    *,
    tz_offset_minutes: int = DEFAULT_TZ_OFFSET_MINUTES,
    now_utc: datetime | None = None,
) -> dict[str, Any]:
    """Compute current-month community incident totals alongside per-user report/volunteer stats."""
    ticket_list = list(tickets)
    end_utc = (now_utc or datetime.now(UTC)).astimezone(UTC)
    upper_utc = end_utc if now_utc is not None else end_utc + timedelta(minutes=5)
    clamped_tz = max(-720, min(840, int(tz_offset_minutes)))
    tz = timezone(timedelta(minutes=clamped_tz))
    wib_now = end_utc.astimezone(tz)
    cal = extract_user_calendar_history(
        ticket_list, actor_user, days=MAX_CALENDAR_HISTORY_DAYS, tz_offset_minutes=clamped_tz, now_utc=end_utc
    )
    buckets: dict[str, dict[str, Any]] = {
        mk: {
            "month_key": mk,
            "label": short,
            "full_label": full,
            "requests": 0,
            "volunteers": 0,
            "resolved": 0,
            "total": 0,
        }
        for mk, short, full in _rolling_12_month_keys(wib_now)
    }

    res_req, res_vol = 0, 0
    for item in cal["items"]:
        is_req, is_res = (
            item.get("activity_type") == "request_ticket",
            str(item.get("status") or "").lower() == "resolved",
        )
        if is_res and is_req:
            res_req += 1
        elif is_res:
            res_vol += 1
        if (bucket := buckets.get(str(item.get("date_key") or "")[:7])) is not None:
            bucket["requests" if is_req else "volunteers"] += 1
            bucket["total"] += 1
            if is_res:
                bucket["resolved"] += 1

    months = list(buckets.values())
    curr_m, prev_m = months[-1], months[-2]
    total_req, total_vol = int(cal["total_requests"]), int(cal["total_volunteers"])
    total_all = total_req + total_vol
    month_days, month_total, month_key, month_label = _build_current_month_breakdown(
        ticket_list, wib_now=wib_now, tz=tz, upper_utc=upper_utc
    )

    return {
        "user_summary": {
            "id": str(actor_user.get("id") or ""),
            "username": str(actor_user.get("username") or ""),
            "display_name": str(actor_user.get("display_name") or actor_user.get("username") or "Warga Siaga"),
            "phone": str(actor_user.get("phone") or "").strip(),
            "role": str(actor_user.get("role") or "reporter"),
            "verified": bool(actor_user.get("verified", False)),
            "profession": str(actor_user.get("profession") or "").strip(),
            "joined_at": actor_user.get("created_at"),
        },
        "tz_offset_minutes": clamped_tz,
        "current_month_key": month_key,
        "current_month_label": month_label,
        "current_month_incidents": month_total,
        "current_month_peak_day": max((d["count"] for d in month_days), default=0),
        "current_month_days": month_days,
        "total_activities": total_all,
        "overall_completion_pct": _safe_pct(res_req + res_vol, total_all),
        "total_requests": total_req,
        "resolved_requests": res_req,
        "requests_this_month": curr_m["requests"],
        "request_delta_month": curr_m["requests"] - prev_m["requests"],
        "request_completion_pct": _safe_pct(res_req, total_req),
        "total_volunteers": total_vol,
        "resolved_volunteers": res_vol,
        "volunteers_this_month": curr_m["volunteers"],
        "volunteer_delta_month": curr_m["volunteers"] - prev_m["volunteers"],
        "volunteer_completion_pct": _safe_pct(res_vol, total_vol),
        "peak_month_total": max((m["total"] for m in months), default=0),
        "months": months,
    }


def summarize_actor_activity_counts(
    tickets: Iterable[Mapping[str, Any]],
    target_user: Mapping[str, Any] | None,
    *,
    fallback_ref: str = "",
) -> tuple[int, int]:
    """Count total request tickets submitted and resolved volunteering missions completed."""
    refs = {
        str((target_user or {}).get("id") or "").strip(),
        str((target_user or {}).get("username") or "").strip(),
        str((target_user or {}).get("display_name") or "").strip(),
        fallback_ref.strip(),
    } - {""}
    if not refs:
        return 0, 0
    refs_low = {r.lower() for r in refs}
    req_count = 0
    vol_done_count = 0
    for ticket in tickets:
        t_ref = str(ticket.get("reporter_ref") or "").strip()
        t_name = str(ticket.get("reporter_name") or "").strip().lower()
        if t_ref in refs or (t_name and t_name in refs_low):
            req_count += 1
        if (
            str(ticket.get("status") or "").lower() == "resolved"
            and _resolve_volunteer_timestamp(ticket, refs) is not None
        ):
            vol_done_count += 1
    return req_count, vol_done_count
