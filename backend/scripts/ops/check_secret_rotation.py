"""Secret rotation schedule evaluator for config/secret_rotation_registry.json (zero secret values)."""

from __future__ import annotations

import argparse
from datetime import UTC, date, datetime
import json
from pathlib import Path
import re
from typing import Any

_REPO_ROOT = Path(__file__).resolve().parents[3]
_DEFAULT_REGISTRY = _REPO_ROOT / "config" / "secret_rotation_registry.json"
_SUSPECT_SECRET_RE = re.compile(
    r"(?:re_[A-Za-z0-9]{20,}|ghp_[A-Za-z0-9]{20,}|AGE-SECRET-KEY-1[A-Z0-9]{20,}|postgresql://[^/\s]+:[^@\s]+@)",
)


def evaluate_secret_rotation(
    registry_path: Path = _DEFAULT_REGISTRY,
    *,
    today: date | None = None,
) -> dict[str, Any]:
    """Evaluate rotation ages and return status counts (ok, due_soon, overdue) without reading .env."""
    raw_text = registry_path.read_text(encoding="utf-8")
    if _SUSPECT_SECRET_RE.search(raw_text):
        raise ValueError("Registry file appears to contain a raw secret literal; only metadata is permitted.")

    data = json.loads(raw_text)
    ref_date = today or datetime.now(UTC).date()
    default_days = int(data.get("default_rotation_days") or 90)
    warn_days = int(data.get("warn_before_days") or 14)

    items: list[dict[str, Any]] = []
    counts = {"ok": 0, "due_soon": 0, "overdue": 0}

    for entry in data.get("secrets") or []:
        rot_days = max(1, int(entry.get("rotation_days") or default_days))
        last_str = str(entry.get("last_rotated_at") or "").strip()
        last_dt = date.fromisoformat(last_str)
        age_days = (ref_date - last_dt).days
        days_remaining = rot_days - age_days
        if days_remaining < 0:
            status = "overdue"
        elif days_remaining <= warn_days:
            status = "due_soon"
        else:
            status = "ok"
        counts[status] += 1
        items.append(
            {
                "id": str(entry["id"]),
                "owner": str(entry.get("owner") or "ops"),
                "rotation_days": rot_days,
                "last_rotated_at": last_str,
                "age_days": age_days,
                "days_remaining": days_remaining,
                "status": status,
                "rotation_mode": str(entry.get("rotation_mode") or "rolling_cutover"),
                "github_environment": str(entry.get("github_environment") or "production"),
            }
        )

    sops_present = (_REPO_ROOT / ".sops.yaml").is_file()
    return {
        "ok": counts["overdue"] == 0,
        "evaluated_on": ref_date.isoformat(),
        "sops_config_present": sops_present,
        "total_secrets": len(items),
        "counts": counts,
        "deprecated_secrets_to_revoke": list(data.get("deprecated_secrets_to_revoke") or []),
        "items": items,
    }


def format_markdown_summary(report: dict[str, Any]) -> str:
    lines = [
        f"### Secret Rotation Audit (`{report['evaluated_on']}`)",
        "",
        f"- **Total Tracked:** `{report['total_secrets']}` | **OK:** `{report['counts']['ok']}` | "
        f"**Due Soon:** `{report['counts']['due_soon']}` | **Overdue:** `{report['counts']['overdue']}`",
        f"- **SOPS Config Present:** `{report['sops_config_present']}`",
        "",
        "| Secret ID | Owner | Last Rotated | Remaining (Days) | Status | Mode |",
        "|---|---|---|---|---|---|",
    ]
    for item in report["items"]:
        lines.append(
            f"| `{item['id']}` | `{item['owner']}` | `{item['last_rotated_at']}` | "
            f"`{item['days_remaining']}` | `{item['status']}` | `{item['rotation_mode']}` |"
        )
    return "\n".join(lines) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description="Check Commensys 90-day secret rotation schedule.")
    parser.add_argument("--registry", default=str(_DEFAULT_REGISTRY))
    parser.add_argument("--markdown", action="store_true", help="Print Markdown summary table instead of JSON")
    parser.add_argument("--fail-on-overdue", action="store_true", help="Exit 1 when any secret is overdue")
    args = parser.parse_args()

    report = evaluate_secret_rotation(Path(args.registry))
    if args.markdown:
        print(format_markdown_summary(report))
    else:
        print(json.dumps(report, indent=2))
    if args.fail_on_overdue and not report["ok"]:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
