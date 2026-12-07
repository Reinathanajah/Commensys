-- Migration 008: Additive Multi-Media Incident Evidence Slots (Photos & Videos up to 5 files / 10 MB)
-- Safe idempotent migration for PostgreSQL 16 + PostGIS on Neon / Docker.

ALTER TABLE public.incidents
    ADD COLUMN IF NOT EXISTS video_url TEXT NOT NULL DEFAULT '',
    ADD COLUMN IF NOT EXISTS media_items JSONB NOT NULL DEFAULT '[]'::jsonb;
