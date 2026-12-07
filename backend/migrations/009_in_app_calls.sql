-- Migration 009: Durable fallback tables for event-scoped WebRTC call signaling & active call locks
CREATE TABLE IF NOT EXISTS public.call_signals (
    id BIGSERIAL PRIMARY KEY,
    call_id TEXT NOT NULL,
    event_id TEXT NOT NULL,
    from_user_id TEXT NOT NULL,
    to_user_id TEXT NOT NULL,
    signal_type TEXT NOT NULL,
    media_type TEXT NOT NULL DEFAULT 'voice',
    payload_json JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at_ms BIGINT NOT NULL,
    expires_at BIGINT NOT NULL
);

CREATE TABLE IF NOT EXISTS public.call_locks (
    user_id TEXT PRIMARY KEY,
    call_id TEXT NOT NULL,
    peer_user_id TEXT NOT NULL,
    event_id TEXT NOT NULL,
    media_type TEXT NOT NULL DEFAULT 'voice',
    expires_at BIGINT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_call_signals_to_exp ON public.call_signals (to_user_id, expires_at);
CREATE INDEX IF NOT EXISTS idx_call_locks_exp ON public.call_locks (expires_at);

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON public.call_signals, public.call_locks TO commencys_app;
        GRANT USAGE, SELECT ON SEQUENCE public.call_signals_id_seq TO commencys_app;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_readonly') THEN
        GRANT SELECT ON public.call_signals, public.call_locks TO commencys_readonly;
    END IF;
END
$$;
