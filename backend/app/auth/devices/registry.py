"""Persistent Admin CLI Ed25519 device key registry with key-pinning & anti-replay nonces."""

from __future__ import annotations

import base64
from collections import OrderedDict
import re
import threading
import time
from typing import Any

from cryptography.exceptions import InvalidSignature, UnsupportedAlgorithm
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from cryptography.hazmat.primitives.serialization import load_der_public_key
from fastapi import HTTPException

from backend.app.cache import redis_client, safe_redis_call
from backend.app.incident_workflow import now_iso

ADMIN_DEVICE_ID_RE = re.compile(r"^AD[0-9A-F]{10,16}$")
NONCE_TTL_SECONDS = 180
MAX_CLOCK_SKEW_SECONDS = 120
_MAX_MEM_NONCES = 20_000
_REDIS_UNAVAILABLE = object()


def b64url_decode(raw: str) -> bytes:
    clean = str(raw or "").strip()
    return base64.urlsafe_b64decode(clean + ("=" * ((4 - len(clean) % 4) % 4)))


def parse_ed25519_public_key(spki_b64url: str) -> Ed25519PublicKey:
    try:
        key = load_der_public_key(b64url_decode(spki_b64url))
    except (UnsupportedAlgorithm, ValueError, TypeError) as exc:
        raise HTTPException(status_code=422, detail="Invalid Ed25519 device public key.") from exc
    if not isinstance(key, Ed25519PublicKey):
        raise HTTPException(status_code=422, detail="Admin device key must use Ed25519.")
    return key


def verify_ed25519_signature(spki_b64url: str, message: str, signature_b64url: str) -> bool:
    try:
        pub = parse_ed25519_public_key(spki_b64url)
        pub.verify(b64url_decode(signature_b64url), message.encode("utf-8"))
        return True
    except (InvalidSignature, HTTPException, ValueError):
        return False


def consume_device_nonce(device_id: str, nonce: str, mem_cache: OrderedDict[str, float], lock: threading.Lock) -> bool:
    """Reject replayed request nonces across Redis cluster and bounded local memory."""
    if not nonce or len(nonce) > 96:
        return False
    redis_key = f"devnonce:{device_id}:{nonce}"
    now = time.time()
    with lock:
        while mem_cache and next(iter(mem_cache.values())) <= now:
            mem_cache.popitem(last=False)
        if redis_key in mem_cache:
            return False
        mem_cache[redis_key] = now + NONCE_TTL_SECONDS
        if len(mem_cache) > _MAX_MEM_NONCES:
            mem_cache.popitem(last=False)
    stored = safe_redis_call(
        lambda: redis_client.set(redis_key, "1", ex=NONCE_TTL_SECONDS, nx=True),
        lambda: _REDIS_UNAVAILABLE,
    )
    return True if stored is _REDIS_UNAVAILABLE else bool(stored)


class AdminDeviceRegistry:
    """In-memory + StateStore + Redis registry for hardware-attested Admin CLI devices."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._devices: dict[str, dict[str, Any]] = {}
        self._nonces: OrderedDict[str, float] = OrderedDict()
        self._store: Any = None

    def bind_store(self, store: Any | None) -> None:
        with self._lock:
            self._store = store
            self._devices.clear()
            self._nonces.clear()
            if store is not None and hasattr(store, "load_admin_devices"):
                for item in store.load_admin_devices():
                    did = str(item.get("device_id") or "").upper()
                    if did:
                        self._devices[did] = dict(item)

    def _hydrate_if_missing(self, device_id: str) -> dict[str, Any] | None:
        store = self._store
        if device_id in self._devices or store is None or not hasattr(store, "load_admin_devices"):
            return self._devices.get(device_id)
        for item in store.load_admin_devices():
            did = str(item.get("device_id") or "").upper()
            if did:
                self._devices[did] = dict(item)
        return self._devices.get(device_id)

    def register_device(
        self,
        *,
        device_id: str,
        owner_user_id: str,
        public_key_spki: str,
        platform: str = "",
        arch: str = "",
        signature_b64url: str | None = None,
    ) -> dict[str, Any]:
        did = str(device_id or "").strip().upper()
        if not ADMIN_DEVICE_ID_RE.match(did):
            raise HTTPException(status_code=422, detail="device_id must match AD<hex> format.")
        clean_spki = str(public_key_spki or "").strip()
        parse_ed25519_public_key(clean_spki)
        stamp = now_iso()
        with self._lock:
            existing = self._hydrate_if_missing(did)
            if existing and not existing.get("revoked"):
                prev_spki = str(existing.get("public_key_spki") or "")
                if prev_spki != clean_spki:
                    # Key pinning prevents identity hijacking unless caller proves possession of pinned key.
                    if not signature_b64url or not verify_ed25519_signature(
                        prev_spki, f"COMMENSYS-KEY-ROTATE\n{did}\n{clean_spki}", signature_b64url
                    ):
                        raise HTTPException(status_code=409, detail="Admin device ID is pinned to a different key.")
            rec = {
                "device_id": did,
                "owner_user_id": str(owner_user_id),
                "public_key_spki": clean_spki,
                "platform": str(platform or "")[:32],
                "arch": str(arch or "")[:24],
                "registered_at": existing["registered_at"] if existing else stamp,
                "last_seen_at": stamp,
                "revoked": False,
            }
            self._devices[did] = rec
            store = self._store
        if store is not None and hasattr(store, "upsert_admin_device"):
            store.upsert_admin_device(rec)
        return dict(rec)

    def list_devices(self) -> list[dict[str, Any]]:
        with self._lock:
            store = self._store
            if store is not None and hasattr(store, "load_admin_devices"):
                for item in store.load_admin_devices():
                    did = str(item.get("device_id") or "").upper()
                    if did:
                        self._devices[did] = dict(item)
            return sorted(
                (dict(v) for v in self._devices.values()), key=lambda d: str(d.get("last_seen_at") or ""), reverse=True
            )

    def revoke_device(self, device_id: str) -> dict[str, Any]:
        did = str(device_id or "").strip().upper()
        with self._lock:
            rec = self._hydrate_if_missing(did)
            if rec is None:
                raise HTTPException(status_code=404, detail="Admin device not found.")
            rec["revoked"] = True
            rec["last_seen_at"] = now_iso()
            store = self._store
        if store is not None and hasattr(store, "upsert_admin_device"):
            store.upsert_admin_device(rec)
        return dict(rec)

    def verify_signed_request(
        self, *, device_id: str, ts_raw: str, nonce: str, signature: str, method: str, path_query: str
    ) -> tuple[bool, str]:
        did = str(device_id or "").strip().upper()
        if not ADMIN_DEVICE_ID_RE.match(did):
            return False, "invalid_device_id_format"
        try:
            ts_sec = float(ts_raw) / (1000.0 if len(str(ts_raw).strip()) > 11 else 1.0)
        except (TypeError, ValueError):
            return False, "invalid_device_timestamp"
        if abs(time.time() - ts_sec) > MAX_CLOCK_SKEW_SECONDS:
            return False, "stale_device_timestamp"
        with self._lock:
            rec = self._hydrate_if_missing(did)
        if rec is None:
            return False, "unregistered_admin_device"
        if rec.get("revoked"):
            return False, "revoked_admin_device"
        canonical = f"COMMENSYS-DEV-V1\n{method.upper()}\n{path_query}\n{ts_raw}\n{nonce}\n{did}"
        if not verify_ed25519_signature(str(rec.get("public_key_spki") or ""), canonical, signature):
            return False, "invalid_device_signature"
        if not consume_device_nonce(did, nonce, self._nonces, self._lock):
            return False, "replayed_device_nonce"
        return True, did


device_registry = AdminDeviceRegistry()
