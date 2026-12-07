"""Explicit opt-in development fixture runner (disabled by default and forbidden in prod)."""

from __future__ import annotations

from typing import Any

from backend.app.config import get_settings

from .demo_reported_seed import ensure_demo_reported_accounts
from .demo_widget_seed import ensure_demo_widget_showcase_events
from .hendra_participants_seed import ensure_hendra_event_participants
from .nov_broadcast_seed import ensure_november_broadcast_seed


def run_explicit_dev_fixtures(state_store: Any) -> None:
    if get_settings().is_production_env:
        raise RuntimeError("Demo seeders are forbidden in production.")
    for fn in (
        ensure_november_broadcast_seed,
        ensure_demo_widget_showcase_events,
        ensure_demo_reported_accounts,
        ensure_hendra_event_participants,
    ):
        fn(state_store)
