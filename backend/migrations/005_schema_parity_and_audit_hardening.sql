-- Migration 005: Schema Parity Alignment, Legacy Column Hardening, & Migration Tracking
-- Idempotent across fresh CI containers (001-004) and pre-bootstrapped Neon/Postgres instances.

CREATE TABLE IF NOT EXISTS public.schema_migrations (
    filename TEXT PRIMARY KEY,
    checksum TEXT NOT NULL DEFAULT '',
    applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

DO $$
DECLARE
    v_type TEXT;
    la_type TEXT;
BEGIN
    SELECT data_type INTO v_type
    FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'incidents' AND column_name = 'voice_duration';

    IF v_type IS NOT NULL AND v_type <> 'text' THEN
        ALTER TABLE public.incidents ALTER COLUMN voice_duration DROP DEFAULT;
        ALTER TABLE public.incidents
            ALTER COLUMN voice_duration TYPE TEXT
            USING CASE
                WHEN voice_duration IS NULL OR voice_duration::text = '0' THEN ''
                ELSE voice_duration::text
            END;
    END IF;
    ALTER TABLE public.incidents ALTER COLUMN voice_duration SET DEFAULT '';
    ALTER TABLE public.incidents ALTER COLUMN voice_duration SET NOT NULL;

    SELECT data_type INTO la_type
    FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'incidents' AND column_name = 'laya_advice';

    IF la_type IS NOT NULL AND la_type <> 'jsonb' THEN
        ALTER TABLE public.incidents ALTER COLUMN laya_advice DROP NOT NULL;
        ALTER TABLE public.incidents ALTER COLUMN laya_advice DROP DEFAULT;
        ALTER TABLE public.incidents
            ALTER COLUMN laya_advice TYPE JSONB
            USING CASE
                WHEN laya_advice IS NULL OR btrim(laya_advice::text) = '' THEN NULL
                WHEN btrim(laya_advice::text) ~ '^[\{\[]' THEN laya_advice::jsonb
                ELSE jsonb_build_object('note', laya_advice::text)
            END;
    END IF;
    ALTER TABLE public.incidents ALTER COLUMN laya_advice DROP NOT NULL;
    ALTER TABLE public.incidents ALTER COLUMN laya_advice DROP DEFAULT;
    ALTER TABLE public.incidents ALTER COLUMN triage_status SET DEFAULT 'pending';

    IF EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'reported_accounts' AND column_name = 'reviewed_by'
    ) THEN
        ALTER TABLE public.reported_accounts ALTER COLUMN reviewed_by DROP NOT NULL;
        ALTER TABLE public.reported_accounts ALTER COLUMN reviewed_by DROP DEFAULT;
    END IF;

    IF EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'security_audit_log' AND column_name = 'actor_id'
    ) THEN
        ALTER TABLE public.security_audit_log ALTER COLUMN actor_id DROP NOT NULL;
        ALTER TABLE public.security_audit_log ALTER COLUMN actor_id SET DEFAULT '';
    END IF;
    IF EXISTS (
        SELECT 1 FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = 'security_audit_log' AND column_name = 'actor_role'
    ) THEN
        ALTER TABLE public.security_audit_log ALTER COLUMN actor_role DROP NOT NULL;
        ALTER TABLE public.security_audit_log ALTER COLUMN actor_role SET DEFAULT '';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_indexes
        WHERE schemaname = 'public' AND tablename = 'security_audit_log' AND indexname = 'idx_security_audit_seq_uniq'
    ) AND NOT EXISTS (
        SELECT 1 FROM public.security_audit_log GROUP BY seq HAVING COUNT(*) > 1
    ) THEN
        CREATE UNIQUE INDEX idx_security_audit_seq_uniq ON public.security_audit_log (seq);
    END IF;

    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_app') THEN
        GRANT USAGE ON SCHEMA public TO commencys_app;
        GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_surveys TO commencys_app;
        GRANT SELECT ON public.schema_migrations TO commencys_app;
        GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO commencys_app;
    END IF;

    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_readonly') THEN
        GRANT USAGE ON SCHEMA public TO commencys_readonly;
        GRANT SELECT ON
            public.assignment_offers,
            public.audit_log,
            public.incidents,
            public.notification_deliveries,
            public.sos_idempotency,
            public.users,
            public.user_presence,
            public.reported_accounts,
            public.security_audit_log,
            public.system_config,
            public.media_blobs,
            public.user_surveys,
            public.schema_migrations
        TO commencys_readonly;
    END IF;
END
$$;
