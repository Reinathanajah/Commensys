# Backward-compatible facade for live user presence tracking.
from __future__ import annotations

from .presence.service import DEFAULT_PRESENCE_TTL_S, PresenceService, presence_service

__all__ = [
    "DEFAULT_PRESENCE_TTL_S",
    "PresenceService",
    "presence_service",
]
