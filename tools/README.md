# @commensys/admin-cli (v1.0.0)

Standalone, zero-dependency Node.js CLI & local loopback Admin Web CAD console for **Commensys**.

## Production Install & Launch

### 1. Build & Verify Portable Archive

```bash
npm pack ./tools
# Verify SHA-256 checksum out-of-band before transferring to operator workstations
```

### 2. Install Globally on Operator Workstation (Node >= 20)

```bash
npm install -g ./commensys-admin-cli-1.0.0.tgz
```

### 3. Provision Local Vault & Verified CAD Bundle

```bash
# Production HTTPS backend (recommended: outbound-only Cloudflare Tunnel / TLS 1.3 Strict)
commencys-admin install --backend https://<backend-host>

# Optional air-gap out-of-band bundle integrity pin
commencys-admin install --backend https://<backend-host> --expected-bundle-sha256 <64-hex-sha256>
```

Enter your admin credentials at the hidden interactive prompt (`username :` / `password :`), or supply temporary session environment variables (`COMMENCYS_ADMIN_USERNAME`, `COMMENCYS_ADMIN_PASSWORD`) to avoid exposing credentials in OS process lists. Re-running `install` preserves your existing `credentialSecret` and pinned `Ed25519` device keypair automatically.

### 4. Launch Local Loopback CAD Console (`127.0.0.1:1880`)

```bash
# Using the globally installed binary (from any directory)
commencys-admin serve --backend http://127.0.0.1:8000 --port 1880

# Or directly via npm from the Commensys repository root
npm --prefix tools start
```

Open `http://127.0.0.1:1880/` in a **dedicated zero-extension browser profile**.

## Security & Air-Gap Guarantees

- **Zero Runtime Dependencies & Zero Embedded Secrets:** `dependencies: {}` in `package.json`; credentials are never shipped inside `.tgz` archives and are sealed per workstation inside `~/.commencys-admin/flows_cred.json` (`AES-256-GCM` + AAD `commencys-nodered-cred-v1`, mode `0700`/`0600`).
- **Loopback, Anti-DNS-Rebinding, & Cross-Port CSRF Protection:** Binds strictly to `127.0.0.1`; validates RFC 1122 loopback `Host` + exact bound port `Origin`, rejects Private Network Access (`Access-Control-Request-Private-Network`) preflights, blocks `Sec-Fetch-Site: same-site`/`cross-site` on `/api/*`, `/ws/*`, and `/runtime-config.js`, and blocks WebSocket CSWSH upgrades.
- **Hardened Loopback-to-Backend Tunnel:** Rejects CRLF (`%0d%0a`), null bytes, and path traversal (`..`, `%2e%2e`, `\`) on HTTP/WS proxy paths; enforces `redirect: "manual"`, 30s upstream timeout, `SameSite=Strict` adapted cookies, and strict TLS >= 1.2 (`rejectUnauthorized: true`) for remote `https://` backends.
- **Self-Contained Strict CSP & Hardware Attestation:** Bundles `assets/vendor/livekit-client.umd.min.js` locally (`script-src 'self'`, zero external CDNs), enforces `CORP`/`COOP: same-origin` and `Permissions-Policy`, registers a pinned hardware-derived `Ed25519` device key (`public.admin_devices`), and requires single-use `X-JIT-Token` elevation for bundle downloads and sensitive actions.
- **Workstation Hygiene:** Use full-disk encryption (BitLocker / FileVault / LUKS), lock `~/.commencys-admin` ACLs to your user account (`icacls "%USERPROFILE%\.commencys-admin" /inheritance:r /grant:r "%USERNAME%:(OI)(CI)F"` on Windows), and revoke compromised workstations immediately via `POST /api/admin/devices/{device_id}/revoke`.
