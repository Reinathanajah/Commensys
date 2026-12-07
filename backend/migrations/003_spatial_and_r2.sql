-- Migration 003: PostGIS Spatial Presence Geometry + Cloudflare R2 Media Metadata Columns
-- Idempotent migration safe for Postgres 16 + PostGIS on Neon / Docker.

ALTER TABLE public.user_presence
    ADD COLUMN IF NOT EXISTS geom public.geography(Point, 4326);

UPDATE public.user_presence
SET geom = ST_SetSRID(ST_MakePoint(longitude, latitude), 4326)::geography
WHERE geom IS NULL
  AND latitude BETWEEN -90 AND 90
  AND longitude BETWEEN -180 AND 180;

CREATE INDEX IF NOT EXISTS idx_user_presence_geom_gist
    ON public.user_presence USING GIST (geom);

ALTER TABLE public.media_blobs
    ADD COLUMN IF NOT EXISTS storage_provider TEXT NOT NULL DEFAULT 'pg_bytea',
    ADD COLUMN IF NOT EXISTS object_key TEXT;

ALTER TABLE public.media_blobs
    ALTER COLUMN data DROP NOT NULL;

CREATE INDEX IF NOT EXISTS idx_media_blobs_provider
    ON public.media_blobs (storage_provider);

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON
            public.user_presence,
            public.users,
            public.system_config,
            public.reported_accounts,
            public.media_blobs
        TO commencys_app;
        GRANT SELECT, INSERT ON public.security_audit_log TO commencys_app;
        GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO commencys_app;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_readonly') THEN
        GRANT SELECT ON
            public.user_presence,
            public.users,
            public.system_config,
            public.reported_accounts,
            public.media_blobs,
            public.security_audit_log
        TO commencys_readonly;
    END IF;
END
$$;
