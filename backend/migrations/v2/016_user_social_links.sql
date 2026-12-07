-- Commensys v2/016: Optional verified Social Media profile URLs (LinkedIn, Facebook) alongside Instagram.

ALTER TABLE public.users
    ADD COLUMN IF NOT EXISTS linkedin TEXT DEFAULT '';

ALTER TABLE public.users
    ADD COLUMN IF NOT EXISTS facebook TEXT DEFAULT '';
