"""Spec-compliant LiveKit SFU JWT access token minting using blind SecretStr settings."""

from __future__ import annotations

import json
import re
import time
from typing import Any

import jwt

_ROOM_SAFE_RE = re.compile(r"[^a-zA-Z0-9:_-]+")


def _read_secret(raw: Any) -> str:
    if raw is None:
        return ""
    if hasattr(raw, "get_secret_value"):
        return str(raw.get_secret_value()).strip()
    return str(raw).strip()


def normalize_livekit_room_name(raw_room: str) -> str:
    cleaned = _ROOM_SAFE_RE.sub("-", str(raw_room or "").strip()).strip("-")
    return (cleaned or "commensys-room")[:96]


def resolve_livekit_credentials(settings: Any) -> tuple[str, str, str]:
    url = str(getattr(settings, "livekit_url", "") or "").strip()
    api_key = _read_secret(getattr(settings, "livekit_api_key", ""))
    api_secret = _read_secret(getattr(settings, "livekit_api_secret", ""))
    return url, api_key, api_secret


def is_livekit_ready(settings: Any) -> bool:
    url, api_key, api_secret = resolve_livekit_credentials(settings)
    return bool(url and api_key and api_secret)


def mint_livekit_participant_token(
    settings: Any,
    *,
    room_name: str,
    identity: str,
    display_name: str,
    role: str = "participant",
    ttl_s: int = 3600,
) -> dict[str, Any]:
    """Mint an HS256 LiveKit AccessToken for one participant without exposing API secrets."""
    url, api_key, api_secret = resolve_livekit_credentials(settings)
    safe_room = normalize_livekit_room_name(room_name)
    safe_id = str(identity or "").strip()
    safe_name = str(display_name or safe_id or "Commensys Participant").strip()[:80]
    if not (url and api_key and api_secret) or not safe_id:
        return {
            "configured": False,
            "url": "",
            "roomName": safe_room,
            "token": "",
            "identity": safe_id,
            "displayName": safe_name,
            "role": role,
        }

    now = int(time.time())
    exp = now + max(120, min(int(ttl_s), 21_600))
    metadata = json.dumps({"role": role, "displayName": safe_name}, ensure_ascii=False, separators=(",", ":"))
    claims: dict[str, Any] = {
        "iss": api_key,
        "sub": safe_id,
        "name": safe_name,
        "nbf": now - 5,
        "exp": exp,
        "jti": f"{safe_id}:{safe_room}:{now}",
        "metadata": metadata,
        "video": {
            "roomJoin": True,
            "room": safe_room,
            "canPublish": True,
            "canSubscribe": True,
            "canPublishData": True,
        },
    }
    token = jwt.encode(claims, api_secret, algorithm="HS256")
    return {
        "configured": True,
        "url": url,
        "roomName": safe_room,
        "token": token if isinstance(token, str) else token.decode("utf-8"),
        "identity": safe_id,
        "displayName": safe_name,
        "role": role,
        "expiresAt": exp,
    }
