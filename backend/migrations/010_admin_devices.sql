-- Migration 009: Cryptographically Attested Admin Devices & Audit Device Attribution

CREATE TABLE IF NOT EXISTS public.admin_devices (
    device_id TEXT PRIMARY KEY,
    owner_user_id TEXT NOT NULL,
    public_key_spki TEXT NOT NULL,
    platform TEXT NOT NULL DEFAULT '',
    arch TEXT NOT NULL DEFAULT '',
    registered_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    revoked BOOLEAN NOT NULL DEFAULT FALSE
);

CREATE INDEX IF NOT EXISTS idx_admin_devices_owner
    ON public.admin_devices (owner_user_id, last_seen_at DESC);

ALTER TABLE public.audit_log
    ADD COLUMN IF NOT EXISTS device_id TEXT;

ALTER TABLE public.security_audit_log
    ADD COLUMN IF NOT EXISTS device_id TEXT;

CREATE INDEX IF NOT EXISTS idx_audit_log_device_id
    ON public.audit_log (device_id) WHERE device_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_security_audit_device_id
    ON public.security_audit_log (device_id) WHERE device_id IS NOT NULL;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON public.admin_devices TO commencys_app;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_readonly') THEN
        GRANT SELECT ON public.admin_devices TO commencys_readonly;
    END IF;
END
$$;
