-- Commensys V2 Migration 015: Durable user encounters & event-scoped call blocks.
-- Mirrors identical tables & indexes in backend/app/persistence/sqlite/schema.py.

CREATE TABLE IF NOT EXISTS public.user_encounters (
    viewer_id TEXT NOT NULL,
    target_id TEXT NOT NULL,
    last_event_id TEXT,
    source TEXT NOT NULL DEFAULT 'profile_view',
    encountered_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (viewer_id, target_id)
);

CREATE INDEX IF NOT EXISTS idx_user_encounters_viewer_recent
    ON public.user_encounters (viewer_id, encountered_at DESC);

CREATE INDEX IF NOT EXISTS idx_user_encounters_target
    ON public.user_encounters (target_id);

CREATE TABLE IF NOT EXISTS public.event_call_blocks (
    blocker_id TEXT NOT NULL,
    blocked_id TEXT NOT NULL,
    event_id TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (blocker_id, blocked_id, event_id)
);

CREATE INDEX IF NOT EXISTS idx_event_call_blocks_blocked_event
    ON public.event_call_blocks (blocked_id, event_id);

CREATE INDEX IF NOT EXISTS idx_event_call_blocks_blocker_event
    ON public.event_call_blocks (blocker_id, event_id);

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.user_encounters, public.event_call_blocks TO commencys_app;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_readonly') THEN
        GRANT SELECT ON TABLE public.user_encounters, public.event_call_blocks TO commencys_readonly;
    END IF;
END
$$;
