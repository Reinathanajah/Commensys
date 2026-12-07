"""Public boundary for responder route & ETA estimation."""

from __future__ import annotations

from typing import Any
from collections.abc import Mapping

import httpx

from .routing import RouteUnavailable, query_osrm_routes


async def estimate_route(
    origin: Mapping[str, Any],
    destination: Mapping[str, Any],
    *,
    assignment_accepted: bool,
    profile: str | None = None,
    alternatives: bool = True,
    osrm_base_url: str | None = None,
    timeout_s: float | None = None,
    transport: httpx.AsyncBaseTransport | None = None,
) -> dict[str, Any]:
    """Estimate road route and ETA, falling back to honest straight-line math when needed."""
    return await query_osrm_routes(
        origin,
        destination,
        assignment_accepted=assignment_accepted,
        profile=profile,
        alternatives=alternatives,
        osrm_base_url=osrm_base_url,
        timeout_s=timeout_s,
        transport=transport,
    )


__all__ = ["RouteUnavailable", "estimate_route"]
