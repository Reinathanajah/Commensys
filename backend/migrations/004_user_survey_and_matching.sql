-- Migration 004: Normalized In-App Survey Table (Profession, Adaptive Interest Profile, & Offer Opt-In)
-- Keeps public.users cleanly at 17 canonical columns while cascading user deletions cleanly.

CREATE TABLE IF NOT EXISTS public.user_surveys (
    user_id TEXT PRIMARY KEY REFERENCES public.users(id) ON DELETE CASCADE,
    profession TEXT NOT NULL DEFAULT '',
    interest_text TEXT NOT NULL DEFAULT '',
    survey_completed BOOLEAN NOT NULL DEFAULT FALSE,
    survey_completed_at TIMESTAMPTZ,
    survey_profile JSONB NOT NULL DEFAULT '{}'::jsonb,
    offer_opt_in BOOLEAN NOT NULL DEFAULT TRUE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_user_surveys_completed
    ON public.user_surveys (survey_completed, offer_opt_in);

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_app') THEN
        GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_surveys TO commencys_app;
    END IF;
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_readonly') THEN
        GRANT SELECT ON public.user_surveys TO commencys_readonly;
    END IF;
END
$$;
