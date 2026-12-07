-- Migration 011: Admin Reported Account Card Archive & Real-Time Dispatched Notification Persistence

ALTER TABLE public.reported_accounts
    ADD COLUMN IF NOT EXISTS dismissed_by_admin BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS dispatched_notifications JSONB NOT NULL DEFAULT '[]'::jsonb;

CREATE INDEX IF NOT EXISTS idx_reported_accounts_visible_created
    ON public.reported_accounts (dismissed_by_admin, created_at DESC);
