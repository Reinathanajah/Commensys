"""3-Tier Cache, Canonical Fallback Store, and Data Invariant Layer (Kalceria Architecture)."""

from __future__ import annotations

from .canonical_fallback_store import (
    ACTIVE_WINDOW_S,
    CanonicalFallbackStore,
    canonical_fallback_store,
    purge_user_redis_footprint,
)
from .invariants import (
    execute_user_footprint_purge,
    get_active_broadcast,
    invalidate_hot_caches,
    is_purged_incident,
    release_active_broadcast,
    sync_incident_volunteer_sets,
)
from .memory import (
    CONSUME_IF_MATCH_LUA,
    INCR_WITH_TTL_LUA,
    MAX_MEM_KEYS,
    PUSH_USER_NOTIF_LUA,
    TOGGLE_USER_RELATION_LUA,
    MemoryRedisFallback,
)
from .redis_client import RedisClientProxy, RedisStatus, redis_client, safe_redis_call
from .session_cache import (
    DIRECTORY_CACHE_KEY,
    DIRECTORY_CACHE_TTL_S,
    HOT_CACHE_KEYS,
    MAX_SESSION_MEM_CACHE,
    SESSION_MEM_TTL_S,
    DirectoryMicroCache,
    SessionMicroCache,
    directory_micro_cache,
    session_micro_cache,
)
from .transport import RedisRemoteTransport, RedisTransportError, is_quota_error_message

__all__ = [
    "ACTIVE_WINDOW_S",
    "CONSUME_IF_MATCH_LUA",
    "DIRECTORY_CACHE_KEY",
    "DIRECTORY_CACHE_TTL_S",
    "DirectoryMicroCache",
    "HOT_CACHE_KEYS",
    "INCR_WITH_TTL_LUA",
    "MAX_MEM_KEYS",
    "MAX_SESSION_MEM_CACHE",
    "PUSH_USER_NOTIF_LUA",
    "CanonicalFallbackStore",
    "MemoryRedisFallback",
    "RedisClientProxy",
    "RedisRemoteTransport",
    "RedisStatus",
    "RedisTransportError",
    "SESSION_MEM_TTL_S",
    "SessionMicroCache",
    "TOGGLE_USER_RELATION_LUA",
    "canonical_fallback_store",
    "directory_micro_cache",
    "execute_user_footprint_purge",
    "get_active_broadcast",
    "invalidate_hot_caches",
    "is_purged_incident",
    "is_quota_error_message",
    "purge_user_redis_footprint",
    "redis_client",
    "release_active_broadcast",
    "safe_redis_call",
    "session_micro_cache",
    "sync_incident_volunteer_sets",
]
