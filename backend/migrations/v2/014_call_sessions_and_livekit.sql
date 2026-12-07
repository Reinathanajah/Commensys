-- Migration v2/014: Authoritative call_sessions persistence for P2P, Voice->Video upgrades,
-- and LiveKit SFU multi-call Lego merge/split lifecycles.

CREATE TABLE IF NOT EXISTS public.call_sessions (
    id TEXT PRIMARY KEY,
    incident_id TEXT NOT NULL,
    room_name TEXT,
    transport_mode TEXT NOT NULL DEFAULT 'p2p',
    media_type TEXT NOT NULL DEFAULT 'voice',
    status TEXT NOT NULL DEFAULT 'ringing',
    initiator_id TEXT NOT NULL,
    participant_ids JSONB NOT NULL DEFAULT '[]'::jsonb,
    merged_into_session_id TEXT,
    source_session_ids JSONB NOT NULL DEFAULT '[]'::jsonb,
    started_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    ended_at TIMESTAMPTZ,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_call_sessions_transport CHECK (transport_mode IN ('p2p', 'livekit')),
    CONSTRAINT chk_call_sessions_media CHECK (media_type IN ('voice', 'video')),
    CONSTRAINT chk_call_sessions_status CHECK (status IN ('ringing', 'active', 'merged', 'ended'))
);

CREATE INDEX IF NOT EXISTS idx_call_sessions_status_updated
    ON public.call_sessions (status, updated_at DESC);

CREATE INDEX IF NOT EXISTS idx_call_sessions_incident
    ON public.call_sessions (incident_id, updated_at DESC);

CREATE INDEX IF NOT EXISTS idx_call_sessions_merged_into
    ON public.call_sessions (merged_into_session_id)
    WHERE merged_into_session_id IS NOT NULL;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.call_sessions TO commencys_app;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_readonly') THEN
        GRANT SELECT ON TABLE public.call_sessions TO commencys_readonly;
    END IF;
END
$$;

