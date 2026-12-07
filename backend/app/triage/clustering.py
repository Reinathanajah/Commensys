"""Real spatio-temporal DBSCAN clustering engine (Haversine distance + time window)."""

from __future__ import annotations

import hashlib
import math
from datetime import datetime, UTC
from typing import Any
from collections.abc import Mapping, Sequence

from backend.app.triage.ai_pipeline import haversine_m

try:
    from sklearn.cluster import DBSCAN as _SklearnDBSCAN
except ImportError:
    _SklearnDBSCAN = None


def _parse_iso_epoch(raw: Any) -> float | None:
    if not isinstance(raw, str) or not raw.strip():
        return None
    try:
        dt = datetime.fromisoformat(raw.strip().replace("Z", "+00:00"))
        return (dt if dt.tzinfo is not None else dt.replace(tzinfo=UTC)).timestamp()
    except ValueError:
        return None


def _categories_match(a: Mapping[str, Any], b: Mapping[str, Any]) -> bool:
    ra, rb = str(a.get("category") or "other").strip().lower(), str(b.get("category") or "other").strip().lower()
    if ra not in {"other", "sos", ""} and rb not in {"other", "sos", ""}:
        return ra == rb
    ea = str(a.get("ai_category") or "").strip().lower() or ra
    eb = str(b.get("ai_category") or "").strip().lower() or rb
    return ea == eb or "sos" in (ea, eb)


def _pub_epoch(t: Mapping[str, Any]) -> float | None:
    raw_st = t.get("stage_timestamps")
    st: Mapping[str, Any] = raw_st if isinstance(raw_st, Mapping) else {}
    return _parse_iso_epoch(t.get("created_at") or st.get("broadcast") or st.get("acknowledged"))


def _finite_coords(t: Mapping[str, Any]) -> tuple[float, float] | None:
    try:
        la, lo = float(t["latitude"]), float(t["longitude"])
        return (la, lo) if math.isfinite(la) and math.isfinite(lo) else None
    except (KeyError, TypeError, ValueError):
        return None


def _norm_dist(a: Mapping[str, Any], b: Mapping[str, Any], *, eps_m: float, window_s: float) -> float:
    if not _categories_match(a, b) or window_s <= 0:
        return math.inf
    ta, tb, ca, cb = _pub_epoch(a), _pub_epoch(b), _finite_coords(a), _finite_coords(b)
    if ta is None or tb is None or ca is None or cb is None:
        return math.inf
    dt_ratio = abs(ta - tb) / window_s
    if dt_ratio > 1.0:
        return dt_ratio + 1.0
    dist_m = haversine_m(ca[0], ca[1], cb[0], cb[1])
    return max(dist_m / eps_m if eps_m > 0 and math.isfinite(dist_m) else math.inf, dt_ratio)


def _pure_dbscan_labels(matrix: list[list[float]], min_samples: int) -> list[int]:
    n = len(matrix)
    adj = [[j for j in range(n) if matrix[i][j] <= 1.0] for i in range(n)]
    core = {i for i, nbrs in enumerate(adj) if len(nbrs) >= min_samples}
    labels = [-1] * n
    cid = 0
    for idx in range(n):
        if labels[idx] != -1 or idx not in core:
            continue
        queue = [idx]
        labels[idx] = cid
        while queue:
            cur = queue.pop(0)
            for nb in adj[cur]:
                if labels[nb] == -1:
                    labels[nb] = cid
                    if nb in core:
                        queue.append(nb)
        cid += 1
    return labels


def _run_dbscan(matrix: list[list[float]], min_samples: int) -> list[int]:
    if _SklearnDBSCAN is not None:
        safe = [[999.0 if not math.isfinite(v) else float(v) for v in row] for row in matrix]
        return [
            int(x) for x in _SklearnDBSCAN(eps=1.0, min_samples=min_samples, metric="precomputed").fit_predict(safe)
        ]
    return _pure_dbscan_labels(matrix, min_samples)


def publish_sort_key(ticket: Mapping[str, Any]) -> tuple[float, str]:
    """Order incidents earliest-publish-first so older reports win duplicate priority."""
    raw_st = ticket.get("stage_timestamps")
    st: Mapping[str, Any] = raw_st if isinstance(raw_st, Mapping) else {}
    ep = _parse_iso_epoch(st.get("broadcast") or ticket.get("created_at") or st.get("acknowledged"))
    return (ep if ep is not None else math.inf, str(ticket.get("id") or ""))


def _build_cluster_meta(
    members: list[Mapping[str, Any]], *, eps_m: float, window_minutes: int, min_samples: int
) -> tuple[str, dict[str, Any]]:
    ordered = sorted(members, key=publish_sort_key)
    ordered_ids = [str(m["id"]) for m in ordered]
    existing_ids = sorted(str(m["cluster_id"]) for m in members if m.get("cluster_id"))
    if existing_ids:
        cluster_id = existing_ids[0]
    else:
        day = str(ordered[0].get("created_at") or "20260101")[:10].replace("-", "")
        digest = (
            hashlib.sha1("|".join(sorted(ordered_ids)).encode("utf-8"), usedforsecurity=False).hexdigest()[:6].upper()
        )
        cluster_id = f"CLS-{day}-{digest}"
    max_dist = max(
        (
            haversine_m(float(a["latitude"]), float(a["longitude"]), float(b["latitude"]), float(b["longitude"]))
            for i, a in enumerate(members)
            for b in members[i + 1 :]
        ),
        default=0.0,
    )
    epochs = [e for e in (_pub_epoch(m) for m in members) if e is not None]
    span_min = round((max(epochs) - min(epochs)) / 60.0, 2) if len(epochs) >= 2 else 0.0
    return cluster_id, {
        "algorithm": "dbscan-spatiotemporal-v1",
        "eps_meters": float(eps_m),
        "window_minutes": int(window_minutes),
        "min_samples": int(min_samples),
        "peer_ids": sorted(ordered_ids),
        "ordered_peer_ids": ordered_ids,
        "primary_incident_id": ordered_ids[0],
        "duplicate_candidate_ids": ordered_ids[1:],
        "priority_by": "publish_time",
        "max_distance_m": round(max_dist, 1),
        "time_span_minutes": span_min,
    }


def compute_dbscan_clusters(
    tickets: Sequence[Mapping[str, Any]], *, eps_m: float = 150.0, window_minutes: int = 30, min_samples: int = 2
) -> dict[str, dict[str, Any]]:
    """Return {ticket_id: {'cluster_id': str, 'cluster_meta': dict}} for clustered active incidents."""
    pool = [
        t
        for t in tickets
        if str(t.get("status") or "").lower() not in {"resolved", "closed", "cancelled"}
        and not bool(t.get("cluster_split_locked"))
        and not bool(t.get("deduplicated_into"))
        and _finite_coords(t) is not None
    ]
    if len(pool) < max(2, min_samples):
        return {}
    window_s = float(max(1, window_minutes)) * 60.0
    matrix = [
        [0.0 if i == j else _norm_dist(pool[i], pool[j], eps_m=eps_m, window_s=window_s) for j in range(len(pool))]
        for i in range(len(pool))
    ]
    groups: dict[int, list[Mapping[str, Any]]] = {}
    for item, lbl in zip(pool, _run_dbscan(matrix, max(2, min_samples))):
        if lbl >= 0:
            groups.setdefault(lbl, []).append(item)
    assignments: dict[str, dict[str, Any]] = {}
    for members in groups.values():
        if len(members) < 2:
            continue
        named = [
            str(m.get("reporter_id") or m.get("reporter_ref")).strip()
            for m in members
            if str(m.get("reporter_id") or m.get("reporter_ref") or "").strip()
        ]
        if len(named) == len(members) and len(set(named)) < 2:
            continue
        cluster_id, meta = _build_cluster_meta(
            members, eps_m=eps_m, window_minutes=window_minutes, min_samples=min_samples
        )
        for m in members:
            assignments[str(m["id"])] = {"cluster_id": cluster_id, "cluster_meta": dict(meta)}
    return assignments


async def cluster_ticket(
    ticket: Mapping[str, Any],
    neighbours: list[Mapping[str, Any]],
    *,
    eps_m: float = 150.0,
    window_minutes: int = 30,
    min_samples: int = 2,
) -> dict[str, Any] | None:
    """Cluster `ticket` against `neighbours`, returning its assignment payload if grouped."""
    return compute_dbscan_clusters(
        [ticket, *neighbours], eps_m=eps_m, window_minutes=window_minutes, min_samples=min_samples
    ).get(str(ticket.get("id")))
