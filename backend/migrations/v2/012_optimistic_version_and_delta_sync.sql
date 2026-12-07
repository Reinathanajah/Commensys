-- Commensys Migration 012: Optimistic concurrency control (`incidents.version`) & incremental delta sync timestamps

ALTER TABLE public.incidents
    ADD COLUMN IF NOT EXISTS version BIGINT NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

CREATE INDEX IF NOT EXISTS idx_incidents_updated_at
    ON public.incidents (updated_at DESC, id);

CREATE INDEX IF NOT EXISTS idx_audit_log_seq
    ON public.audit_log (seq ASC);
