-- Migration 000: Bootstrap local PostgreSQL application & read-only roles before 001_initial_schema.sql
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_app') THEN
        CREATE ROLE commencys_app LOGIN PASSWORD 'commencys-local-only';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commencys_readonly') THEN
        CREATE ROLE commencys_readonly LOGIN PASSWORD 'commencys-readonly-only';
    END IF;
END $$;
