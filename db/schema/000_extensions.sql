-- giv database · Version 1.0 · 21 Dec 2026
-- 000_extensions.sql : extensions, schema, roles and shared helper functions.
-- Plain PostgreSQL 16 (Azure Database for PostgreSQL flexible server). ORM-agnostic.
-- On Azure, allow-list the extensions first (server parameter azure.extensions): PGCRYPTO, CITEXT, PG_TRGM, VECTOR.
-- No secrets and no real data belong in this file.

CREATE EXTENSION IF NOT EXISTS pgcrypto;   -- gen_random_uuid(), digest()
CREATE EXTENSION IF NOT EXISTS citext;     -- case-insensitive email
CREATE EXTENSION IF NOT EXISTS pg_trgm;    -- name search
CREATE EXTENSION IF NOT EXISTS vector;     -- pgvector; first used by giv.sam_memory_items in Phase 2

CREATE SCHEMA IF NOT EXISTS giv;

-- Roles. Passwords / managed identities are configured outside this file.
--   giv_app     : the API at runtime. Subject to row-level security on every table.
--   giv_service : background workers (outbox relay, schedulers, sync). Policies grant it what it needs.
--   giv_migrator: owns the objects and runs migrations. Never used by the API.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'giv_app')      THEN CREATE ROLE giv_app NOLOGIN;      END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'giv_service')  THEN CREATE ROLE giv_service NOLOGIN;  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'giv_migrator') THEN CREATE ROLE giv_migrator NOLOGIN; END IF;
END $$;

ALTER SCHEMA giv OWNER TO giv_migrator;
GRANT USAGE ON SCHEMA giv TO giv_app, giv_service;

-- The API sets the signed-in user once per transaction:  SET LOCAL app.user_id = '<users.id>';
-- SET LOCAL (not SET) so the value cannot leak between pooled connections.
CREATE OR REPLACE FUNCTION giv.current_user_id() RETURNS uuid
LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('app.user_id', true), '')::uuid
$$;

-- Keeps updated_at current on every UPDATE.
CREATE OR REPLACE FUNCTION giv.touch_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END $$;

ALTER FUNCTION giv.current_user_id() OWNER TO giv_migrator;
ALTER FUNCTION giv.touch_updated_at() OWNER TO giv_migrator;
