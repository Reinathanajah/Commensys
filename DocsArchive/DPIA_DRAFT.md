# Data Protection Impact Assessment (DPIA) Draft — Commensys

> **Status:** Technical Draft (non-legal engineering assessment for DPO / legal counsel review under **UU No. 27 Tahun 2022 Pasal 34**).
> **Scope:** Community emergency reporting, 5 km spatial volunteer dispatch, live presence tracking, and automated Laya AI triage.

---

## 1. Description of High-Risk Processing Activities

1. **Geolocation & Live Presence Tracking:**
   - Reporters submit incident coordinates (GPS or manual map pin); volunteers optionally broadcast live presence heartbeats to receive `5 km` radius-scoped alerts and post-acceptance OSRM navigation.
2. **Automated Triage Profiling (Laya SystemOne AI):**
   - Incident titles, descriptions, and voice transcripts are classified asynchronously (`POST /v1/systemone`) to suggest category and urgency (`P1`–`P4`) without overriding the reporter's original category.
3. **Emergency Media Attachments:**
   - Photos, voice notes, and short videos attached to incidents may incidentally capture faces, voices, or bystanders.

## 2. Necessity & Proportionality Controls

- **Strict Purpose Limitation:** Commensys is a community coordination platform (not a replacement for official emergency services `110`/`112`/`113`/`118`/`119`). Location and media are collected strictly for incident coordination.
- **Coordinate Coarsening (`COARSE_DECIMALS=3`):** Unaccepted broadcast alerts round coordinates to ~111 m and omit exact coordinates until an authorized volunteer explicitly accepts the assignment.
- **Short Retention Windows:** Terminal incident media is automatically deleted after `168 hours` (`MEDIA_RETENTION_HOURS=168`); offline presence rows are purged after `24 hours` (`PRESENCE_RETENTION_HOURS=24`); expired WebRTC call signals/locks are purged automatically.

## 3. Risk Matrix & Technical Mitigations

| Risk | Likelihood | Impact | Technical Mitigation Implemented | Residual Risk |
|---|---|---|---|---|
| Exposure of reporter/bystander PII to AI inference host | Medium | High | `redact_pii_for_ai` (`backend/app/triage/pii_redactor.py`) strips NIK, phones, emails, and account numbers prior to Laya egress | Low |
| Pinpoint location leakage to third-party traffic API | Medium | Medium | `tomtom_client.py` rounds coordinates to 4 decimals (~11 m) and sends zero user IDs | Low |
| Unfair or erroneous automated AI urgency classification | Medium | High | Non-blocking AI triage (never blocks volunteer accept); reporter & admin can invoke `POST /api/incidents/{id}/triage-appeal` (UU PDP Pasal 10) to flag `needs_review=True` | Low |
| Resurrection of erased accounts after DR restore | Medium | High | PII-free `deleted_account_tombstones` table + post-restore tombstone replay script | Low |
| Unauthorized access to uploaded emergency photos/videos | Low | High | Private Cloudflare R2 bucket only + authenticated RBAC & 60s HMAC scoped tickets (`/api/media/ticket`) | Low |
| Secret compromise / prolonged JWT exposure | Low | High | Dual-key JWT `kid` rotation, 90-day rotation registry, `gitleaks` history audit, Redis JTI revocation | Low |

## 4. Open Legal / Governance Sign-Off Items

- Formal designation of Data Protection Officer (DPO / PPDP) contact and publication of Indonesian legal Terms & Privacy full text.
- Confirmation of cross-border transfer contractual clauses (DPA/SCC) with Neon, Cloudflare, Upstash, Resend, and TomTom.
- Enable `REQUIRE_REGISTRATION_CONSENT=true` in production once the Flutter registration consent checkbox UI (Wave 3 Point 4) is merged and released to all active mobile clients.

