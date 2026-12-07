-- Migration 006: Durable pairwise user call blocks & event mutes
CREATE TABLE IF NOT EXISTS public.user_blocks (
    blocker_id TEXT NOT NULL,
    blocked_id TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (blocker_id, blocked_id)
);

CREATE TABLE IF NOT EXISTS public.user_mutes (
    muter_id TEXT NOT NULL,
    muted_id TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    PRIMARY KEY (muter_id, muted_id)
);

CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked ON public.user_blocks (blocked_id);
CREATE INDEX IF NOT EXISTS idx_user_mutes_muted ON public.user_mutes (muted_id);

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_blocks, public.user_mutes TO commencys_app;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_readonly') THEN
        GRANT SELECT ON public.user_blocks, public.user_mutes TO commencys_readonly;
    END IF;
END
$$;
