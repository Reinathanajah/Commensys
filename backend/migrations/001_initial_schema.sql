-- Skema Commencys — hasil pg_dump dari basis data yang berjalan di server.
--
-- Sumber  : vector-server.tail53166f.ts.net:10000 / commencys
-- Peran   : commencys_app (hanya baca; tidak punya hak DDL)
-- Perintah: pg_dump --schema-only --no-owner
-- Tanggal : 15 Oktober 2026
--
-- Berkas ini menggantikan kerangka komentar sebelumnya. Isinya adalah struktur yang
-- benar-benar ada di server, bukan rancangan. Dokumen docs/databases/DATABASE.md
-- menyebut beberapa berkas migrasi (.up.sql/.down.sql, provision_roles.sql) yang
-- tidak pernah ada di repositori; berkas ini adalah satu-satunya sumber skema.
--
-- Catatan saat memulihkan:
-- 1. `--no-owner` dipakai karena peran commencys_migrator ditolak oleh gateway publik.
--    Objek akan dimiliki oleh peran yang menjalankan pemulihan.
-- 2. Direktif khusus pg_dump 18 telah dibersihkan agar kompatibel penuh dengan
--    PostgreSQL 16 + PostGIS (Neon maupun Docker).
-- 3. Hak akses ikut tersimpan. Itulah yang menjaga audit_log tetap append-only:
--    commencys_app hanya menerima SELECT dan INSERT pada tabel itu.
-- 4. Berkas ini belum pernah diuji pulih ke basis data kosong.

--
-- PostgreSQL database dump
--

-- Dumped from database version 16.15 (Ubuntu 16.15-1.pgdg24.04+2)
-- Dumped by pg_dump version 18.2 (sanitized for PostgreSQL 16)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

-- *not* creating schema, since initdb creates it


--
-- Name: postgis; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS postgis WITH SCHEMA public;


--
-- Name: EXTENSION postgis; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON EXTENSION postgis IS 'PostGIS geometry and geography spatial types and functions';


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: assignment_offers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.assignment_offers (
    id text NOT NULL,
    incident_id text NOT NULL,
    volunteer_ref text NOT NULL,
    offered_by text NOT NULL,
    status text NOT NULL,
    offered_at timestamp with time zone DEFAULT now() NOT NULL,
    responded_at timestamp with time zone,
    response_note text
);


--
-- Name: audit_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.audit_log (
    seq bigint NOT NULL,
    incident_id text NOT NULL,
    actor text NOT NULL,
    action text NOT NULL,
    model_version text,
    detail jsonb DEFAULT '{}'::jsonb NOT NULL,
    at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: audit_log_seq_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.audit_log_seq_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: audit_log_seq_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.audit_log_seq_seq OWNED BY public.audit_log.seq;


--
-- Name: incidents; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.incidents (
    id text NOT NULL,
    title text NOT NULL,
    description text DEFAULT ''::text NOT NULL,
    category text NOT NULL,
    severity text NOT NULL,
    geom public.geography(Point,4326) NOT NULL,
    accuracy_m double precision,
    location_source text NOT NULL,
    reporter_ref text,
    urgency character(2) NOT NULL,
    urgency_source text NOT NULL,
    status text NOT NULL,
    accepted_by text,
    resolved_at timestamp with time zone,
    ai_category text,
    ai_confidence double precision,
    ai_suggested_urgency text,
    ai_urgency_conf double precision,
    needs_review boolean DEFAULT false NOT NULL,
    cluster_id text,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: notification_deliveries; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.notification_deliveries (
    id text NOT NULL,
    offer_id text NOT NULL,
    channel text NOT NULL,
    status text NOT NULL,
    attempted_at timestamp with time zone DEFAULT now() NOT NULL,
    delivered_at timestamp with time zone
);


--
-- Name: sos_idempotency; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sos_idempotency (
    ticket_id text NOT NULL,
    request_hash text NOT NULL,
    expires_at timestamp with time zone NOT NULL
);


--
-- Name: audit_log seq; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_log ALTER COLUMN seq SET DEFAULT nextval('public.audit_log_seq_seq'::regclass);


--
-- Name: assignment_offers assignment_offers_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assignment_offers
    ADD CONSTRAINT assignment_offers_pkey PRIMARY KEY (id);


--
-- Name: audit_log audit_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_log
    ADD CONSTRAINT audit_log_pkey PRIMARY KEY (seq);


--
-- Name: incidents incidents_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.incidents
    ADD CONSTRAINT incidents_pkey PRIMARY KEY (id);


--
-- Name: notification_deliveries notification_deliveries_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notification_deliveries
    ADD CONSTRAINT notification_deliveries_pkey PRIMARY KEY (id);


--
-- Name: sos_idempotency sos_idempotency_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sos_idempotency
    ADD CONSTRAINT sos_idempotency_pkey PRIMARY KEY (ticket_id);


--
-- Name: incidents_geom_gist; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX incidents_geom_gist ON public.incidents USING gist (geom);


--
-- Name: incidents_status_urgency; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX incidents_status_urgency ON public.incidents USING btree (status, urgency);


--
-- Name: incidents_time; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX incidents_time ON public.incidents USING btree (created_at);


--
-- Name: sos_idempotency_expires_at_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX sos_idempotency_expires_at_idx ON public.sos_idempotency USING btree (expires_at);


--
-- Name: sos_idempotency_request_hash_uniq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX sos_idempotency_request_hash_uniq ON public.sos_idempotency USING btree (request_hash);


--
-- Name: assignment_offers assignment_offers_incident_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.assignment_offers
    ADD CONSTRAINT assignment_offers_incident_id_fkey FOREIGN KEY (incident_id) REFERENCES public.incidents(id);


--
-- Name: audit_log audit_log_incident_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_log
    ADD CONSTRAINT audit_log_incident_id_fkey FOREIGN KEY (incident_id) REFERENCES public.incidents(id);


--
-- Name: notification_deliveries notification_deliveries_offer_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notification_deliveries
    ADD CONSTRAINT notification_deliveries_offer_id_fkey FOREIGN KEY (offer_id) REFERENCES public.assignment_offers(id);


--
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: -
--

GRANT USAGE ON SCHEMA public TO commencys_app;
GRANT USAGE ON SCHEMA public TO commencys_readonly;


--
-- Name: TABLE assignment_offers; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.assignment_offers TO commencys_app;
GRANT SELECT ON TABLE public.assignment_offers TO commencys_readonly;


--
-- Name: TABLE audit_log; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT ON TABLE public.audit_log TO commencys_app;
GRANT SELECT ON TABLE public.audit_log TO commencys_readonly;


--
-- Name: SEQUENCE audit_log_seq_seq; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,USAGE ON SEQUENCE public.audit_log_seq_seq TO commencys_app;


--
-- Name: TABLE incidents; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.incidents TO commencys_app;
GRANT SELECT ON TABLE public.incidents TO commencys_readonly;


--
-- Name: TABLE notification_deliveries; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.notification_deliveries TO commencys_app;
GRANT SELECT ON TABLE public.notification_deliveries TO commencys_readonly;


--
-- Name: TABLE sos_idempotency; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.sos_idempotency TO commencys_app;
GRANT SELECT ON TABLE public.sos_idempotency TO commencys_readonly;


--
-- PostgreSQL database dump complete
--

