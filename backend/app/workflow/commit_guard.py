from __future__ import annotations

import copy
from typing import Any
from collections.abc import Awaitable, Callable, Iterable, MutableMapping


def snapshot_tickets(
    tickets: Iterable[MutableMapping[str, Any]],
) -> list[tuple[MutableMapping[str, Any], dict[str, Any]]]:
    """Capture deep copies of in-memory tickets before mutating them."""
    return [(ticket, copy.deepcopy(dict(ticket))) for ticket in tickets]


def restore_tickets(snapshots: list[tuple[MutableMapping[str, Any], dict[str, Any]]]) -> None:
    """Restore mutated in-memory tickets in-place to preserve dict references."""
    for ticket, original in snapshots:
        ticket.clear()
        ticket.update(original)


async def commit_with_rollback(
    *,
    commit_fn: Callable[..., Awaitable[None]],
    record_fn: Callable[[dict[str, Any]], dict[str, Any]],
    ticket: MutableMapping[str, Any],
    entry: dict[str, Any],
    snapshots: list[tuple[MutableMapping[str, Any], dict[str, Any]]],
    commit_kwargs: dict[str, Any] | None = None,
) -> None:
    """Persist ticket + audit transactionally; rollback memory if persistence fails."""
    try:
        await commit_fn(ticket, entry, **(commit_kwargs or {}))
    except (
        BaseException
    ):  # broad-except-boundary: restores in-memory ticket snapshots on any persist failure and re-raises
        restore_tickets(snapshots)
        raise
    record_fn(entry)
