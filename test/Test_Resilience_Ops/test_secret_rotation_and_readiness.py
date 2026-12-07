"""Tests for 90-day secret rotation schedule evaluator."""

from __future__ import annotations

from datetime import date
import json
from pathlib import Path

import pytest

from backend.scripts.ops.check_secret_rotation import evaluate_secret_rotation, format_markdown_summary


def test_secret_rotation_registry_is_clean_and_evaluates_statuses(tmp_path: Path) -> None:
    real_report = evaluate_secret_rotation(today=date(2026, 11, 25))
    assert real_report["ok"] is True
    assert real_report["total_secrets"] >= 10
    assert real_report["sops_config_present"] is True
    md = format_markdown_summary(real_report)
    assert "auth_jwt_secret" in md

    custom_reg = tmp_path / "registry.json"
    custom_reg.write_text(
        json.dumps(
            {
                "default_rotation_days": 90,
                "warn_before_days": 14,
                "secrets": [
                    {"id": "fresh_key", "last_rotated_at": "2026-11-01", "rotation_days": 90},
                    {"id": "soon_key", "last_rotated_at": "2026-09-01", "rotation_days": 90},
                    {"id": "stale_key", "last_rotated_at": "2026-06-01", "rotation_days": 90},
                ],
            }
        ),
        encoding="utf-8",
    )
    res = evaluate_secret_rotation(custom_reg, today=date(2026, 11, 25))
    assert res["ok"] is False
    assert res["counts"] == {"ok": 1, "due_soon": 1, "overdue": 1}

    leaked_reg = tmp_path / "leaked.json"
    leaked_reg.write_text('{"secrets": [], "oops": "re_1234567890abcdefghijklmno"}', encoding="utf-8")
    with pytest.raises(ValueError, match="raw secret"):
        evaluate_secret_rotation(leaked_reg)

