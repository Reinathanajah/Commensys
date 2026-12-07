# Commensys Operational & Incident Response Runbook (`RUNBOOK.md`)

> **Scope:** Operational response for backend API (`api.commensys.my.id`), PostgreSQL 16 + PostGIS, Redis cache, Cloudflare R2, Resend Email, Laya AI, OSRM routing, and **UU PDP 3×24-hour data breach response**.
> **Security Rule:** Never print `.env` contents, raw DSNs, API tokens, or unmasked user emails into terminal logs, tickets, or chat.

---

## 1. Quick Health Triage

1. Probe public non-secret health telemetry:
   - `GET https://api.commensys.my.id/health`
   - `GET https://api.commensys.my.id/health/dependencies`
2. Expected healthy invariants:
   - `status: "ok"`, `degraded: false`
   - `dependencies.postgis.reachable: true` (verify `tls: true` when connected to cloud Neon)
   - `dependencies.redis.reachable: true`, `ping: "PONG"`
   - `dependencies.media_service.writable: true`, `storage_backend: "cloudflare_r2"`
   - `dependencies.laya.reachable: true` (`status_code: 200`)
   - `dependencies.email_otp.mode: "resend"`, `email_auth_enabled: true`, `otp_dev_hint_enabled: false`
   - `dependencies.osrm.profiles.{driving,motorcycle,foot}.reachable: true`

### Known Degraded Patterns & Remediation

| Symptom | Root Cause | Remediation |
|---|---|---|
| `email_otp.mode == "local_outbox"` while `resend_configured == true` | `EMAIL_AUTH_ENABLED=false` in server `.env` | Set `EMAIL_AUTH_ENABLED=true`, `OTP_DEV_HINT_ENABLED=false`, restart `commensys-api` |
| `osrm.profiles.motorcycle.reachable == false` (`ConnectError`) | `osrm-motorcycle` container (`:5001`) stopped or missing `.local/osrm/motorcycle/indonesia-latest.osrm` | Verify `docker compose --profile routing ps`, check `.osrm` volume files, restart `osrm-motorcycle` |
| `laya.reachable == false` or `404` | Broken tunnel route or wrong `LAYA_CLASSIFY_PATH` | Set `LAYA_BASE_URL=http://127.0.0.1:<port>` (loopback same-host), `LAYA_CLASSIFY_PATH=/v1/systemone`, `LAYA_TIMEOUT_S=45.0` |
| `postgis.tls == false` on cloud DB | Missing `sslmode=require` on Neon DSN | Enforce `POSTGRES_SSLMODE=require` and `-pooler` Neon endpoint |

---

## 2. Disaster Recovery (Backup, Restore, & Tombstone Replay)

- **Redis Policy:** Redis (local or Upstash) is strictly an ephemeral **cache & coordination tier** (rate limits, OTP, JWT revocation, pub/sub). It is NOT backed up; on Redis cold restart, PostgreSQL remains the sole canonical source of truth.
- **Neon PITR Limit:** Verified Neon project retention is **`6.0 hours`** on the current tier. Daily encrypted `pg_dump` backups to Cloudflare R2 (`30-day` retention) are the primary disaster recovery layer beyond 6 hours.
- **Restore Order (Mandatory for UU PDP Erasure Integrity):**
  1. Restore encrypted `.sql.gz.age` snapshot into target PostgreSQL 16 + PostGIS instance.
  2. Run idempotent migrations: `.venv/bin/python -B backend/scripts/apply_migrations.py --dsn "<TARGET_DSN>"`.
  3. **Replay account deletion tombstones** (`deleted_account_tombstones`) BEFORE exposing traffic so deleted accounts never resurrect.
  4. Verify smoke health (`/health`, `/health/dependencies`) and record measured **RTO** and **RPO**.

---

## 3. UU PDP Data Breach Escalation Playbook (3×24 Hours — Pasal 46)

If unauthorized disclosure, credential leakage, or DB compromise is suspected:

1. **T+0 to T+2h (Containment):**
   - Enable admin remote freeze if active abuse is ongoing (`POST /api/admin/remote-control`).
   - Rotate compromised credentials immediately (dual-key JWT `AUTH_JWT_SECRET` + `AUTH_JWT_KEY_ID`, DB role passwords, R2/Resend/TomTom keys).
   - Revoke exposed tokens and preserve tamper-evident `security_audit_log` hash chain.
2. **T+2h to T+24h (Forensic Assessment):**
   - Identify affected data categories, user count, time window, and root cause.
   - Verify whether exposed data included PII (email/phone/location) vs hashed/redacted fields.
3. **Before T+72h (Mandatory Notification — UU PDP Pasal 46):**
   - Notify affected Data Subjects (`email` via Resend or in-app advisory) and the Personal Data Protection Authority (**Lembaga PDP**) in writing covering:
     1. Personal data disclosed,
     2. When and how the breach occurred,
     3. Containment and remediation actions taken.
4. **Post-Incident (T+7d):**
   - Publish post-mortem, update `config/secret_rotation_registry.json`, and run `gitleaks` full-history verification.

---

## 4. Scheduled Maintenance & Secret Rotation

- **90-Day Secret Rotation:** Tracked in `config/secret_rotation_registry.json` (JWT dual-key `kid`, Postgres roles, Redis, Cloudflare R2, Resend, Laya, TomTom).
- **Retention Sweeper:** Runs automatically in `pending_sweeper.py` -> `run_pdp_retention_sweep` (`168h` terminal media GC, `7d` audit archival, `24h` stale offline presence, expired call signals/locks & SOS idempotency).

