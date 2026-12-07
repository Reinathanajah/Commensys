-- Migration 007: Durable per-user device timezone offset persistence
CREATE TABLE IF NOT EXISTS public.user_timezones (
    user_id TEXT PRIMARY KEY,
    tz_offset_minutes INTEGER NOT NULL DEFAULT 420,
    tz_name TEXT NOT NULL DEFAULT '',
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_timezones TO commencys_app;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_readonly') THEN
        GRANT SELECT ON public.user_timezones TO commencys_readonly;
    END IF;
END
$$;
