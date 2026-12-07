# Security Policy

## Scope & Non-Emergency Charter

Commensys is a community incident-reporting and volunteer-coordination platform. It is **not** a replacement for official emergency services (`110`, `112`, `113`, `118`, `119` / SPGDT).

## Security Controls in Place

- **Authentication & Authorization:** HS256 JWT tokens with revocation tracking, `scrypt$` password hashing, optional Resend Email OTP, and single-use JIT elevation tokens (`X-JIT-Token`) for privileged admin mutations.
- **Public Surface Closure:** In production (`APP_ENV=production`), `assert_production_security_invariants()` fails closed unless strong `AUTH_JWT_SECRET` / `ADMIN_CREDENTIAL_SECRET` are set and public docs/web surfaces (`SERVE_DOCS_ON_PUBLIC=false`, `SERVE_PUBLIC_WEB=false`, `OTP_DEV_HINT_ENABLED=false`) are disabled.
- **Admin Dispatch Console (`@commensys/admin-cli`):** Runs locally over loopback (`127.0.0.1:1880`) with zero npm runtime dependencies, AES-256-GCM encrypted credential vault (`flows_cred.json`), and Ed25519 device attestation.
- **Coordinate Privacy & Audit Integrity:** Public/unaccepted volunteer feeds expose only coarsened coordinates (`COARSE_DECIMALS=3`) and strip exact coordinates from WebSocket frames; `public.audit_log` is enforced append-only (`GRANT SELECT, INSERT`) for `commencys_app` with SHA-256 hash chaining.
- **Automated Security Gates:** Every push and PR runs `gitleaks`, `bandit` SAST, `ruff --select S`, `pip-audit`, adversarial OWASP/auth-bypass tests (`test/Test_Security_External/`), and ephemeral Schemathesis DAST checks.

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities. Report privately via GitHub Security Advisories on this repository or contact the maintainers listed in `.github/CODEOWNERS`. Include:

1. Affected endpoint, module, or client surface.
2. Minimal reproduction steps or proof-of-concept request.
3. Estimated impact and suggested remediation if available.

We aim to acknowledge reports within 72 hours and coordinate disclosure once a fix is verified in `main`.
