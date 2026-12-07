"""Redis + SQL fallback anti-replay nonces, single-call pair locks, and signal delivery queue."""

from __future__ import annotations

import hashlib
import json
import logging
import threading
import time
from collections import OrderedDict
from typing import Any
from collections.abc import Mapping

from backend.app.cache import canonical_fallback_store
from backend.app.cache.redis_client import redis_client, safe_redis_call
from backend.app.persistence.storage import StateStorageError

_LOGGER = logging.getLogger("commencys.calls.locks")
_STORE_ERRORS = (StateStorageError, RuntimeError, OSError, ValueError)
_LOCAL_LOCK = threading.Lock()
_LOCAL_NONCES: OrderedDict[str, float] = OrderedDict()


def resolve_state_store(rt: Any) -> Any | None:
    store = getattr(rt, "store", None)
    return store if store is not None else getattr(canonical_fallback_store, "_store_ref", None)


def _lock_key(uid: str) -> str:
    return f"call:lock:{uid}"


def _signal_key(uid: str) -> str:
    return f"call:signals:{uid}"


def _packet_sig(pkt: dict[str, Any], ts: int) -> tuple[str, str, int, str]:
    body = json.dumps(pkt.get("payload") or {}, sort_keys=True, ensure_ascii=False, separators=(",", ":"))
    digest = hashlib.sha1(body.encode("utf-8"), usedforsecurity=False).hexdigest()[:12]
    return (str(pkt.get("call_id") or ""), str(pkt.get("signal_type") or ""), ts, digest)


def claim_signal_nonce(from_user_id: str, nonce: str, *, ttl_s: int = 120) -> bool:
    """Return True if nonce is fresh; False on replay within ttl_s."""
    key = f"call:nonce:{from_user_id}:{nonce}"
    claimed = safe_redis_call(lambda: bool(redis_client.set(key, "1", ex=max(30, ttl_s), nx=True)), lambda: None)
    if claimed is not None:
        return bool(claimed)
    now = time.monotonic()
    with _LOCAL_LOCK:
        for stale in [k for k, exp in _LOCAL_NONCES.items() if exp <= now]:
            _LOCAL_NONCES.pop(stale, None)
        if key in _LOCAL_NONCES:
            return False
        _LOCAL_NONCES[key] = now + ttl_s
        while len(_LOCAL_NONCES) > 4096:
            _LOCAL_NONCES.popitem(last=False)
        return True


def _read_redis_lock(uid: str) -> dict[str, Any] | None:
    raw = safe_redis_call(lambda: redis_client.get(_lock_key(uid)), lambda: None)
    if not raw:
        return None
    try:
        data = json.loads(raw) if isinstance(raw, str) else raw
        return dict(data) if isinstance(data, dict) else None
    except (ValueError, TypeError) as exc:
        _LOGGER.warning("Ignoring invalid Redis call lock JSON for %s: %s", uid, type(exc).__name__)
        return None


def _safe_store_call(fn: Any, *args: Any, default: Any = None, **kwargs: Any) -> Any:
    try:
        return fn(*args, **kwargs)
    except _STORE_ERRORS as exc:
        _LOGGER.warning("Call lock store fallback %s failed: %s", getattr(fn, "__name__", "op"), type(exc).__name__)
        return default


def _is_lock_conflict(existing: Mapping[str, Any] | None, *, call_id: str, peer_id: str) -> bool:
    if not existing:
        return False
    ex_call = str(existing.get("call_id") or "")
    ex_peer = str(existing.get("peer_user_id") or "")
    return ex_call != call_id and ex_peer != peer_id


def get_call_lock(rt: Any, user_id: str) -> dict[str, Any] | None:
    hit = _read_redis_lock(user_id)
    if hit is not None:
        return hit
    store = resolve_state_store(rt)
    if store is not None and hasattr(store, "get_call_lock"):
        return _safe_store_call(store.get_call_lock, user_id)
    return None


def acquire_call_pair_lock(
    rt: Any,
    caller_id: str,
    callee_id: str,
    *,
    call_id: str,
    event_id: str,
    media_type: str,
    ttl_s: int = 60,
    caller_multi_line: bool = False,
    callee_multi_line: bool = False,
) -> tuple[bool, dict[str, Any] | None]:
    lock_pairs = [
        (uid, peer)
        for uid, peer, skip in (
            (caller_id, callee_id, caller_multi_line),
            (callee_id, caller_id, callee_multi_line),
        )
        if not skip
    ]
    if not lock_pairs:
        return True, None
    for uid, peer in lock_pairs:
        existing = _read_redis_lock(uid)
        if _is_lock_conflict(existing, call_id=call_id, peer_id=peer):
            return False, existing
    store = resolve_state_store(rt)
    if store is not None and hasattr(store, "acquire_call_pair_lock"):
        for uid, peer in lock_pairs:
            cur = _safe_store_call(store.get_call_lock, uid) if hasattr(store, "get_call_lock") else None
            if (
                cur
                and not _is_lock_conflict(cur, call_id=call_id, peer_id=peer)
                and str(cur.get("call_id") or "") != call_id
            ):
                _safe_store_call(store.release_call_locks, uid, call_id=str(cur.get("call_id") or ""))
        extra_kw: dict[str, Any] = {}
        if caller_multi_line or callee_multi_line:
            extra_kw = {"caller_multi_line": caller_multi_line, "callee_multi_line": callee_multi_line}
        ok, conflict = _safe_store_call(
            store.acquire_call_pair_lock,
            caller_id,
            callee_id,
            call_id=call_id,
            event_id=event_id,
            media_type=media_type,
            ttl_s=ttl_s,
            default=(True, None),
            **extra_kw,
        )
        if not ok:
            return False, conflict
    exp = int(time.time()) + ttl_s
    for uid, peer in lock_pairs:
        body = json.dumps(
            {
                "user_id": uid,
                "call_id": call_id,
                "peer_user_id": peer,
                "event_id": event_id,
                "media_type": media_type,
                "expires_at": exp,
            }
        )
        safe_redis_call(lambda u=uid, b=body: redis_client.set(_lock_key(u), b, ex=ttl_s), lambda: False)  # type: ignore[misc]
    return True, None


def set_user_group_call_lock(
    rt: Any,
    user_id: str,
    *,
    call_id: str,
    event_id: str,
    media_type: str,
    replace_call_id: str | None = None,
    ttl_s: int = 180,
) -> tuple[bool, dict[str, Any] | None]:
    """Bind a single user's call lock to a group call session, optionally upgrading an existing call_id."""
    uid = str(user_id or "").strip()
    if not uid:
        return True, None
    existing = get_call_lock(rt, uid)
    if existing is not None:
        ex_cid = str(existing.get("call_id") or "")
        if ex_cid not in {call_id, str(replace_call_id or "")}:
            return False, existing
        if ex_cid != call_id:
            release_call_locks(rt, uid, call_id=ex_cid)
    return acquire_call_pair_lock(
        rt,
        uid,
        "group",
        call_id=call_id,
        event_id=event_id,
        media_type=media_type,
        ttl_s=ttl_s,
        caller_multi_line=False,
        callee_multi_line=True,
    )


def refresh_call_locks(rt: Any, *user_ids: str, call_id: str, ttl_s: int = 60) -> None:
    uids = tuple(str(u) for u in user_ids if u)
    if not uids:
        return
    store = resolve_state_store(rt)
    if store is not None and hasattr(store, "refresh_call_locks"):
        _safe_store_call(store.refresh_call_locks, uids, call_id=call_id, ttl_s=ttl_s)
    for uid in uids:
        cur = _read_redis_lock(uid)
        if cur and str(cur.get("call_id") or "") == call_id:
            cur["expires_at"] = int(time.time()) + ttl_s
            safe_redis_call(lambda u=uid, c=cur: redis_client.set(_lock_key(u), json.dumps(c), ex=ttl_s), lambda: False)  # type: ignore[misc]


def release_call_locks(rt: Any, *user_ids: str, call_id: str | None = None) -> None:
    uids = tuple(str(u) for u in user_ids if u)
    if not uids:
        return
    store = resolve_state_store(rt)
    if store is not None and hasattr(store, "release_call_locks"):
        _safe_store_call(store.release_call_locks, *uids, call_id=call_id)
    for uid in uids:
        cur = _read_redis_lock(uid)
        if cur is None or call_id is None or str(cur.get("call_id") or "") == call_id:
            safe_redis_call(lambda u=uid: redis_client.delete(_lock_key(u)), lambda: 0)  # type: ignore[misc]


def enqueue_call_signal(rt: Any, to_user_id: str, packet: dict[str, Any], *, ttl_s: int = 90) -> None:
    raw = json.dumps(packet, ensure_ascii=False, separators=(",", ":"))
    key = _signal_key(to_user_id)
    pushed = safe_redis_call(
        lambda: redis_client.pipeline().rpush(key, raw).ltrim(key, -80, -1).expire(key, ttl_s).execute(),
        lambda: None,
    )
    if pushed is None:
        store = resolve_state_store(rt)
        if store is not None and hasattr(store, "enqueue_call_signal"):
            try:
                store.enqueue_call_signal(packet, ttl_s=ttl_s)
            except _STORE_ERRORS as exc:
                _LOGGER.warning("Call signal SQL enqueue fallback failed: %s", type(exc).__name__)


def pop_call_signals(rt: Any, user_id: str, *, after_ms: int = 0) -> list[dict[str, Any]]:
    key = _signal_key(user_id)
    res = safe_redis_call(lambda: redis_client.pipeline().lrange(key, 0, -1).delete(key).execute(), lambda: None)
    out: list[dict[str, Any]] = []
    seen: set[tuple[str, str, int, str]] = set()
    for raw in res[0] if res and len(res) > 0 and res[0] else ():
        try:
            pkt = json.loads(raw) if isinstance(raw, str) else dict(raw)
        except (ValueError, TypeError) as exc:
            _LOGGER.warning("Skipped malformed call signal payload for %s: %s", user_id, type(exc).__name__)
            continue
        ts = int(pkt.get("created_at_ms") or 0)
        sig = _packet_sig(pkt, ts)
        if ts > after_ms and sig not in seen:
            seen.add(sig)
            out.append(pkt)
    store = resolve_state_store(rt)
    if store is not None and hasattr(store, "pop_call_signals"):
        try:
            rows = store.pop_call_signals(user_id, after_ms=after_ms)
        except _STORE_ERRORS as exc:
            _LOGGER.warning("Call signal SQL pop fallback failed for %s: %s", user_id, type(exc).__name__)
            rows = ()
        for pkt in rows:
            ts = int(pkt.get("created_at_ms") or 0)
            sig = _packet_sig(pkt, ts)
            if ts > after_ms and sig not in seen:
                seen.add(sig)
                out.append(pkt)
    out.sort(key=lambda item: int(item.get("created_at_ms") or 0))
    return out


def _should_drop_signal(raw_entry: Any, *, call_id: str | None, from_user_id: str | None) -> bool:
    try:
        pkt = json.loads(raw_entry) if isinstance(raw_entry, str) else raw_entry
    except (ValueError, TypeError):
        return False
    if not isinstance(pkt, Mapping):
        return False
    if from_user_id and str(pkt.get("from_user_id") or "") != from_user_id:
        return False
    if call_id and str(pkt.get("call_id") or "") != call_id:
        return False
    return bool(call_id or from_user_id)


def clear_call_signals(rt: Any, user_id: str, *, call_id: str | None = None, from_user_id: str | None = None) -> None:
    key = _signal_key(user_id)
    if from_user_id or call_id:
        res = safe_redis_call(lambda: redis_client.pipeline().lrange(key, 0, -1).delete(key).execute(), lambda: None)
        kept = [
            r
            for r in (res[0] if res and res[0] else ())
            if not _should_drop_signal(r, call_id=call_id, from_user_id=from_user_id)
        ]
        if kept:
            safe_redis_call(lambda: redis_client.pipeline().rpush(key, *kept).expire(key, 90).execute(), list)
        if from_user_id and not call_id:
            return
    else:
        safe_redis_call(lambda: redis_client.delete(key), lambda: 0)
    store = resolve_state_store(rt)
    if store is not None and hasattr(store, "clear_call_signals"):
        try:
            store.clear_call_signals(user_id, call_id=call_id)
        except _STORE_ERRORS as exc:
            _LOGGER.warning("Call signal SQL clear fallback failed for %s: %s", user_id, type(exc).__name__)
