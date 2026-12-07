# Privacy & Data Retention Policy (`PRIVACY.md`)

This document describes how Commensys processes, minimizes, retains, transfers, and deletes personal data in alignment with **Indonesia Law No. 27 of 2022 on Personal Data Protection (UU PDP)** and **GDPR** data-minimization principles.

- **Policy Version:** `2026-04-v1` (live metadata exposed at `GET /api/legal/current`)
- **DPO / Privacy Contact:** `privacy@commensys.my.id`

## 1. Record of Processing Activities (RoPA)

| Data Category | Purpose | Legal / Operational Basis | Storage Tier | Retention / Disposal |
|---|---|---|---|---|
| Account identity (`username`, `display_name`, `email`, optional `phone`, `scrypt$` password hash) | Account authentication, role verification, and incident ownership | Explicit consent during registration (`user_consents`, UU PDP Pasal 20) | PostgreSQL 16 (`public.users`) | Active until self-delete (`DELETE /api/auth/me`) or admin deletion |
| Consent ledger (`policy_type`, `policy_version`, `accepted_at`, `ip_hash`, `user_agent`) | Auditable proof of user consent to Privacy Policy & Terms | Statutory compliance (UU PDP Pasal 20 & 22) | PostgreSQL 16 (`public.user_consents`) | Append-only audit evidence |
| Incident reports (`title`, `description`, `category`, timestamps, optional photo/voice/video) | Community situational awareness, non-blocking AI triage, and volunteer coordination | Explicit user submission (SOS / report) | PostgreSQL 16 + private Cloudflare R2 | Media attachments purged after `168h` post-terminal (`resolved`/`cancelled`) |
| Location & live presence (`latitude`, `longitude`, heartbeat `user_presence`) | `5 km` radius-scoped dispatch (`BROADCAST_RADIUS_M=5000`), DBSCAN deduplication (`150m/30m`), and post-acceptance OSRM routing | Explicit device location permission or manual map pin | PostgreSQL 16 + Redis cache | Offline `user_presence` purged after `24h` (`PRESENCE_RETENTION_HOURS=24`) |
| WebRTC signaling (`call_signals`, `call_locks`) & SOS idempotency keys | Ephemeral voice/video call setup and duplicate SOS protection | Contractual / operational necessity | PostgreSQL 16 + Redis | Purged automatically once `expires_at` elapses (`retention_sweeper.py`) |
| Volunteer interest survey (`profession`, `interest_text`, `offer_opt_in`) | Matching nearby incidents to willing volunteers | Explicit opt-in | PostgreSQL 16 (`public.user_surveys`) | Active until user updates or deletes account |
| Security & dispatch audit trail (`audit_log`, `security_audit_log`) | Tamper-evident hash-chained accountability for dispatch, moderation, and security events | Legitimate security & accountability interest | PostgreSQL 16 + R2 JSON archive | Archived automatically after `7 days` (`AUDIT_ARCHIVE_DAYS=7`) |
| Account deletion tombstones (`user_id`, `email_sha256`, `deleted_at`) | Prevent deleted accounts from resurrecting after disaster-recovery restores | Statutory erasure integrity (UU PDP Pasal 43) | PostgreSQL 16 (`public.deleted_account_tombstones`) | PII-free SHA-256 hash retained for post-restore replay |

## 2. Privacy-by-Design Safeguards

- **Coordinate Coarsening (`COARSE_DECIMALS=3`):** Broadcast and unaccepted volunteer queues expose only approximate coordinates (~111 m grid) and strip exact `latitude`/`longitude` fields from WebSocket broadcast frames until an authorized volunteer formally accepts the incident.
- **PII Redaction Before AI Egress (`pii_redactor.py`):** Before incident text or voice transcripts are sent to Laya AI (`/v1/systemone` and `/v1/systemone/batch`), Indonesian NIKs (16 digits), phone numbers, email addresses, and bank/card sequences are automatically replaced with `[REDACTED_*]` placeholders without altering the stored report.
- **Third-Party Coordinate Minimization (`tomtom_client.py`):** Live traffic queries sent to TomTom round origin/destination coordinates to 4 decimal places (~11 m precision).
- **Private Media Access:** Uploaded photos, audio notes, and videos are stored in private storage (`local_db` or private Cloudflare R2 bucket) and served exclusively behind authenticated RBAC or 60-second scoped URL tickets (`/api/media/ticket`).
- **Log Redaction:** Query-string tokens (`?token=...`), `Bearer` headers, and recipient emails in operational warnings (`mask_email_for_log`) are redacted before logging; `/health/dependencies` never discloses host filesystem paths or internal upstream URLs.
- **Zero Ad Tracking:** Commensys contains no third-party advertising SDKs, analytics trackers, or commercial data brokers.

## 3. Cross-Border Data Transfer Safeguards (UU PDP Pasal 56)

| Sub-processor | Role | Region / Protection |
|---|---|---|
| **Neon (AWS `ap-southeast-1`)** | Managed PostgreSQL 16 + PostGIS database | TLS-encrypted transport (`sslmode=require`), isolated DB roles (`commencys_app`, `commencys_readonly`), daily `age`-encrypted R2 backup |
| **Cloudflare R2** | Private object storage for incident media & audit archives | Private bucket only, SigV4 signed server-side requests, 168-hour terminal media GC |
| **Upstash Redis / Local Redis** | Ephemeral cache, rate limiting, OTP, JWT revocation | Treated strictly as volatile cache (zero canonical source of truth); TLS (`rediss://`) for remote tier |
| **Resend** | Transactional OTP, password reset, and deletion notices (`commensys.my.id`) | Verified SPF/DKIM/DMARC sender domain; minimal transactional payload only |
| **TomTom Routing API** | Optional live traffic ETA fusion | 4-decimal rounded coordinates only; zero user identifiers sent |
| **Laya AI (`laya-serve`)** | Self-hosted incident urgency/category classification | PII-redacted text only (`redact_pii_for_ai`) |

## 4. Data Retention, Erasure, & Data Subject Rights

- **Automated Retention Sweeper (`backend/app/workflow/retention_sweeper.py`):** Runs periodically alongside the maintenance loop to enforce: (1) `168h` terminal media GC (`backend/app/media/retention.py`), (2) `7d` audit log archival (`backend/app/audit/archiver.py`), (3) expired `call_signals`, `call_locks`, and `sos_idempotency` pruning, and (4) `24h` stale offline `user_presence` cleanup.
- **Self-Service Account Deletion (`DELETE /api/auth/me`):** Users may permanently delete their account and immediately purge active Redis sessions/footprints (`purge_user_redis_footprint`). Self-deleted email addresses enter a configurable 7-day re-registration cooldown (`ACCOUNT_DELETION_COOLDOWN_DAYS=7`), while accounts deleted by an administrator receive a permanent re-registration ban. Both paths write a PII-free SHA-256 tombstone (`deleted_account_tombstones`) to prevent post-restore resurrection while preserving the last-admin safety invariant.
- **UU PDP Data Subject Rights Endpoints:**
  - `GET /api/legal/current`: Public disclosure of active policy versions, retention windows, and DPO contact.
  - `GET /api/auth/me/export`: Self-service JSON portability export (UU PDP Pasal 13, rate-limited to 5 requests per 24 hours, excludes `password_hash`, audited as `pdp_data_export`).
  - `POST /api/incidents/{id}/triage-appeal`: Right to request human manual review of automated AI triage decisions (UU PDP Pasal 10), flagging `needs_review=True` on the Admin CAD queue.
- **Staging Hygiene:** Demo/sandbox datasets are excluded from production cutover and purgeable via `dummy/backend/scripts/purge_demo_data.py`.
