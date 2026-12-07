## Summary

<!-- Describe what changed and why. Link related issues if any. -->

## Scope
- [ ] Backend (`backend/app/`, `backend/migrations/`)
- [ ] Flutter Client (`lib/`, `android/`)
- [ ] Admin CLI / CAD Web (`tools/`, `web/`)
- [ ] CI / Infra / Docs

## Verification Checklist
- [ ] `ruff check`, `ruff format --check`, `mypy --follow-imports=silent backend/app`, & `bandit -ll` pass
- [ ] `pytest -q` passes with isolated SQLite + `MemoryRedisFallback` (zero live prod credentials)
- [ ] `node --test` passes (for `tools/` or `web/` changes)
- [ ] `flutter analyze --no-pub` & `flutter test --no-pub --timeout 25s` pass (for `lib/` changes)
- [ ] No secrets, `.env` contents, PII, static `.html` routes, or `LICENSE` bloat introduced
- [ ] Preserves Non-112/SPGDT charter and coordinate privacy (`COARSE_DECIMALS=3`)
