"""Commensys backend package initializer enforcing centralized pycache placement."""

from __future__ import annotations

from .pycache_pipeline import configure_pycache

configure_pycache()
