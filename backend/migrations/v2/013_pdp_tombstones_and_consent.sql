-- Commensys Migration 013: UU PDP Consent Ledger, Deleted Account Tombstones, & AI Triage Appeal Columns

CREATE TABLE IF NOT EXISTS public.deleted_account_tombstones (
    user_id TEXT PRIMARY KEY,
    email_sha256 TEXT NOT NULL,
    deleted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    reason TEXT NOT NULL DEFAULT 'self_delete',
    actor TEXT NOT NULL DEFAULT 'self',
    replayed_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_deleted_account_tombstones_deleted_at
    ON public.deleted_account_tombstones (deleted_at DESC);

CREATE TABLE IF NOT EXISTS public.user_consents (
    id BIGSERIAL PRIMARY KEY,
    user_id TEXT NOT NULL,
    policy_type TEXT NOT NULL,
    policy_version TEXT NOT NULL,
    accepted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ip_hash TEXT,
    user_agent TEXT
);

CREATE INDEX IF NOT EXISTS idx_user_consents_user_accepted
    ON public.user_consents (user_id, accepted_at DESC);

ALTER TABLE public.incidents
    ADD COLUMN IF NOT EXISTS triage_appeal_status TEXT,
    ADD COLUMN IF NOT EXISTS triage_appeal_reason TEXT,
    ADD COLUMN IF NOT EXISTS triage_appeal_requested_at TIMESTAMPTZ;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_app') THEN
        GRANT SELECT, INSERT, UPDATE ON TABLE public.deleted_account_tombstones TO commencys_app;
        GRANT SELECT, INSERT ON TABLE public.user_consents TO commencys_app;
        GRANT USAGE, SELECT ON SEQUENCE public.user_consents_id_seq TO commencys_app;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_readonly') THEN
        GRANT SELECT ON TABLE public.deleted_account_tombstones TO commencys_readonly;
        GRANT SELECT ON TABLE public.user_consents TO commencys_readonly;
    END IF;
END $$;

