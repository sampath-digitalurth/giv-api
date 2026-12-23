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
-- giv database · Version 1.0 · 21 Dec 2026
-- 001_sprint1.sql : Sprint 1 (21 Dec – 3 Jan) – accounts, getting started, Care Circle with invites, Home.
-- Conventions: UUID primary keys; timestamptz in UTC; the user's IANA time zone is stored where local time matters;
-- soft delete through deleted_at; created_by / updated_by reference giv.users.

-- ============================== Identity & accounts ==============================

CREATE TABLE giv.users (
  id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  email                   citext NOT NULL,
  email_verified          boolean NOT NULL DEFAULT false,
  display_name            text NOT NULL,
  given_name              text,
  family_name             text,
  phone                   text,
  avatar_file_id          uuid,
  time_zone               text NOT NULL DEFAULT 'UTC',
  locale                  text NOT NULL DEFAULT 'en-US',
  status                  text NOT NULL DEFAULT 'active' CHECK (status IN ('active','suspended','deletion_pending','deleted')),
  is_demo                 boolean NOT NULL DEFAULT false,
  onboarding_completed_at timestamptz,
  last_seen_at            timestamptz,
  created_at              timestamptz NOT NULL DEFAULT now(),
  updated_at              timestamptz NOT NULL DEFAULT now(),
  deleted_at              timestamptz
);
CREATE UNIQUE INDEX users_email_active_uq ON giv.users (email) WHERE deleted_at IS NULL;
CREATE INDEX users_display_name_trgm ON giv.users USING gin (display_name gin_trgm_ops);

-- One row per sign-in identity. No passwords are stored: Microsoft Entra External ID authenticates.
-- object_id (oid) is the stable tenant-wide id; subject (sub) is pairwise per application.
CREATE TABLE giv.user_identities (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid NOT NULL REFERENCES giv.users(id),
  provider    text NOT NULL DEFAULT 'entra_external_id',
  issuer      text NOT NULL,
  tenant_id   text NOT NULL,
  object_id   text NOT NULL,
  subject     text NOT NULL,
  federated_idp text,
  last_login_at timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (issuer, tenant_id, object_id),
  UNIQUE (issuer, subject)
);
CREATE INDEX user_identities_user_idx ON giv.user_identities (user_id);

CREATE TABLE giv.user_devices (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id          uuid NOT NULL REFERENCES giv.users(id),
  platform         text NOT NULL CHECK (platform IN ('ios','android','web')),
  push_provider    text CHECK (push_provider IN ('apns','fcm')),
  push_token       text,
  push_environment text CHECK (push_environment IN ('sandbox','production')),
  push_enabled     boolean NOT NULL DEFAULT false,
  push_token_updated_at timestamptz,
  invalidated_at   timestamptz,
  invalid_reason   text,
  app_version      text,
  os_version       text,
  device_model     text,
  locale           text,
  time_zone        text,
  last_seen_at     timestamptz,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX user_devices_token_uq ON giv.user_devices (push_provider, push_token) WHERE push_token IS NOT NULL AND invalidated_at IS NULL;
CREATE INDEX user_devices_user_idx ON giv.user_devices (user_id);

CREATE TABLE giv.account_deletion_requests (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid NOT NULL REFERENCES giv.users(id),
  requested_via  text NOT NULL CHECK (requested_via IN ('in_app','web','support')),
  status         text NOT NULL DEFAULT 'requested' CHECK (status IN ('requested','scheduled','completed','cancelled')),
  requested_at   timestamptz NOT NULL DEFAULT now(),
  scheduled_for  timestamptz,
  completed_at   timestamptz,
  cancelled_at   timestamptz,
  note           text
);
CREATE INDEX account_deletion_requests_user_idx ON giv.account_deletion_requests (user_id);
CREATE INDEX account_deletion_requests_due_idx ON giv.account_deletion_requests (scheduled_for) WHERE status = 'scheduled';

-- Registry of files held in Azure Blob Storage. Only the reference lives here, never the bytes.
CREATE TABLE giv.stored_files (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id  uuid NOT NULL REFERENCES giv.users(id),
  circle_id      uuid,
  purpose        text NOT NULL CHECK (purpose IN ('avatar','recipient_photo','medication_photo','label_scan','message_attachment','voice_note','sam_attachment','article_media','partner_logo','other')),
  container      text NOT NULL,
  blob_path      text NOT NULL,
  content_type   text NOT NULL,
  byte_size      bigint NOT NULL CHECK (byte_size >= 0),
  sha256         bytea,
  scan_status    text NOT NULL DEFAULT 'pending' CHECK (scan_status IN ('pending','clean','rejected')),
  created_at     timestamptz NOT NULL DEFAULT now(),
  deleted_at     timestamptz,
  UNIQUE (container, blob_path)
);
CREATE INDEX stored_files_owner_idx ON giv.stored_files (owner_user_id);
CREATE INDEX stored_files_circle_idx ON giv.stored_files (circle_id) WHERE circle_id IS NOT NULL;
ALTER TABLE giv.users ADD CONSTRAINT users_avatar_file_fk FOREIGN KEY (avatar_file_id) REFERENCES giv.stored_files(id);

-- ============================== Care Circle & roles ==============================

-- The person cared for ("family member" in the client's words). user_id stays NULL until they can log in (Phase 2).
CREATE TABLE giv.care_recipients (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid REFERENCES giv.users(id),
  display_name   text NOT NULL,
  preferred_name text,
  date_of_birth  date,
  pronouns       text,
  photo_file_id  uuid REFERENCES giv.stored_files(id),
  time_zone      text NOT NULL DEFAULT 'UTC',
  notes          text,
  is_demo        boolean NOT NULL DEFAULT false,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  created_by     uuid REFERENCES giv.users(id),
  updated_by     uuid REFERENCES giv.users(id),
  deleted_at     timestamptz
);
CREATE UNIQUE INDEX care_recipients_user_uq ON giv.care_recipients (user_id) WHERE user_id IS NOT NULL;

-- One Care Circle per person cared for. It is the tenant boundary for row-level security.
CREATE TABLE giv.care_circles (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  care_recipient_id  uuid NOT NULL REFERENCES giv.care_recipients(id),
  name               text NOT NULL,
  status             text NOT NULL DEFAULT 'active' CHECK (status IN ('active','archived')),
  is_demo            boolean NOT NULL DEFAULT false,
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now(),
  created_by         uuid REFERENCES giv.users(id),
  updated_by         uuid REFERENCES giv.users(id),
  deleted_at         timestamptz,
  UNIQUE (care_recipient_id)
);
ALTER TABLE giv.stored_files ADD CONSTRAINT stored_files_circle_fk FOREIGN KEY (circle_id) REFERENCES giv.care_circles(id);

-- Roles and permissions are data, so new roles (care recipient, clinician) need no schema change.
CREATE TABLE giv.circle_roles (
  code            text PRIMARY KEY,
  label           text NOT NULL,
  is_caregiver    boolean NOT NULL,
  rank            smallint NOT NULL,
  available_phase text NOT NULL CHECK (available_phase IN ('phase_1','phase_2'))
);
CREATE TABLE giv.permissions (
  code        text PRIMARY KEY,
  label       text NOT NULL,
  category    text NOT NULL
);
CREATE TABLE giv.role_default_permissions (
  role_code       text NOT NULL REFERENCES giv.circle_roles(code),
  permission_code text NOT NULL REFERENCES giv.permissions(code),
  PRIMARY KEY (role_code, permission_code)
);

-- The many-to-many link: one user can be in many circles with a different role in each.
CREATE TABLE giv.circle_memberships (
  id                        uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id                 uuid NOT NULL REFERENCES giv.care_circles(id),
  user_id                   uuid NOT NULL REFERENCES giv.users(id),
  role_code                 text NOT NULL REFERENCES giv.circle_roles(code),
  relationship_to_recipient text,
  status                    text NOT NULL DEFAULT 'active' CHECK (status IN ('active','suspended','left','removed')),
  joined_at                 timestamptz NOT NULL DEFAULT now(),
  left_at                   timestamptz,
  last_viewed_at            timestamptz,
  invited_by                uuid REFERENCES giv.users(id),
  created_at                timestamptz NOT NULL DEFAULT now(),
  updated_at                timestamptz NOT NULL DEFAULT now(),
  created_by                uuid REFERENCES giv.users(id),
  updated_by                uuid REFERENCES giv.users(id),
  deleted_at                timestamptz
);
CREATE UNIQUE INDEX circle_memberships_uq ON giv.circle_memberships (circle_id, user_id) WHERE deleted_at IS NULL;
CREATE INDEX circle_memberships_user_idx ON giv.circle_memberships (user_id) WHERE deleted_at IS NULL AND status = 'active';

-- Per-membership overrides on top of the role defaults (for example: appointments but not check-ins).
CREATE TABLE giv.membership_permissions (
  membership_id   uuid NOT NULL REFERENCES giv.circle_memberships(id),
  permission_code text NOT NULL REFERENCES giv.permissions(code),
  effect          text NOT NULL CHECK (effect IN ('allow','deny')),
  granted_by      uuid REFERENCES giv.users(id),
  granted_at      timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (membership_id, permission_code)
);

CREATE TABLE giv.circle_invitations (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id          uuid NOT NULL REFERENCES giv.care_circles(id),
  email              citext NOT NULL,
  invited_name       text,
  role_code          text NOT NULL REFERENCES giv.circle_roles(code),
  relationship_to_recipient text,
  permission_overrides jsonb NOT NULL DEFAULT '{}'::jsonb,
  token_hash         bytea NOT NULL UNIQUE,
  status             text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','accepted','declined','expired','revoked')),
  message            text,
  expires_at         timestamptz NOT NULL,
  last_sent_at       timestamptz,
  send_count         integer NOT NULL DEFAULT 0,
  invited_by         uuid NOT NULL REFERENCES giv.users(id),
  accepted_by_user_id uuid REFERENCES giv.users(id),
  accepted_at        timestamptz,
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX circle_invitations_pending_uq ON giv.circle_invitations (circle_id, email) WHERE status = 'pending';
CREATE INDEX circle_invitations_email_idx ON giv.circle_invitations (email) WHERE status = 'pending';

CREATE TABLE giv.consent_records (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id           uuid NOT NULL REFERENCES giv.users(id),
  care_recipient_id uuid REFERENCES giv.care_recipients(id),
  consent_type      text NOT NULL CHECK (consent_type IN ('terms','privacy_policy','ai_data_use','sam_memory','journal_shared_with_sam','voice_input','health_data_sharing','clinician_sharing','community_guidelines','marketing')),
  document_version  text NOT NULL,
  granted           boolean NOT NULL,
  granted_at        timestamptz NOT NULL DEFAULT now(),
  revoked_at        timestamptz,
  source            text NOT NULL DEFAULT 'app'
);
CREATE INDEX consent_records_user_idx ON giv.consent_records (user_id, consent_type, granted_at DESC);

-- ============================== Settings ==============================
-- Created in Sprint 1 because the profile switcher needs it; the Settings screen itself arrives in Sprint 3.
CREATE TABLE giv.user_settings (
  user_id                 uuid PRIMARY KEY REFERENCES giv.users(id),
  default_circle_id       uuid REFERENCES giv.care_circles(id),
  last_viewed_profile     text NOT NULL DEFAULT 'self' CHECK (last_viewed_profile IN ('self','recipient')),
  week_starts_on          smallint NOT NULL DEFAULT 0 CHECK (week_starts_on BETWEEN 0 AND 6),
  app_lock_enabled        boolean NOT NULL DEFAULT false,
  walkthrough_completed_at timestamptz,
  explore_caregiving_level smallint CHECK (explore_caregiving_level BETWEEN 0 AND 100),
  me_time_weekly_goal     smallint NOT NULL DEFAULT 5,
  contacts_permission     text CHECK (contacts_permission IN ('granted','denied','not_asked')),
  extras                  jsonb NOT NULL DEFAULT '{}'::jsonb,
  updated_at              timestamptz NOT NULL DEFAULT now()
);

-- ============================== Onboarding ==============================

CREATE TABLE giv.conditions (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code        text NOT NULL UNIQUE,
  label       text NOT NULL,
  sort_order  smallint NOT NULL DEFAULT 0,
  is_other    boolean NOT NULL DEFAULT false,
  is_active   boolean NOT NULL DEFAULT true,
  list_version integer NOT NULL DEFAULT 1
);
CREATE TABLE giv.care_recipient_conditions (
  care_recipient_id uuid NOT NULL REFERENCES giv.care_recipients(id),
  condition_id      uuid NOT NULL REFERENCES giv.conditions(id),
  circle_id         uuid NOT NULL REFERENCES giv.care_circles(id),
  other_text        text,
  source            text NOT NULL DEFAULT 'survey',
  created_at        timestamptz NOT NULL DEFAULT now(),
  created_by        uuid REFERENCES giv.users(id),
  PRIMARY KEY (care_recipient_id, condition_id)
);

-- Versioned survey definitions: the 5-question survey can grow to 10 or 15 by adding rows.
CREATE TABLE giv.survey_definitions (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code         text NOT NULL,
  version      integer NOT NULL,
  title        text NOT NULL,
  audience     text NOT NULL DEFAULT 'caregiver' CHECK (audience IN ('caregiver','invited_caregiver','care_recipient','clinician')),
  status       text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','published','retired')),
  published_at timestamptz,
  created_at   timestamptz NOT NULL DEFAULT now(),
  UNIQUE (code, version)
);
CREATE TABLE giv.survey_questions (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  survey_definition_id uuid NOT NULL REFERENCES giv.survey_definitions(id),
  code                 text NOT NULL,
  position             smallint NOT NULL,
  tier                 text NOT NULL DEFAULT 'brief' CHECK (tier IN ('brief','core','optional')),
  prompt               text NOT NULL,
  help_text            text,
  answer_type          text NOT NULL CHECK (answer_type IN ('single_choice','multi_choice','text','number','scale')),
  is_required          boolean NOT NULL DEFAULT false,
  follow_up_of_question_id uuid REFERENCES giv.survey_questions(id),
  config               jsonb NOT NULL DEFAULT '{}'::jsonb,
  UNIQUE (survey_definition_id, code),
  UNIQUE (survey_definition_id, position)
);
CREATE TABLE giv.survey_question_options (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  question_id  uuid NOT NULL REFERENCES giv.survey_questions(id),
  code         text NOT NULL,
  label        text NOT NULL,
  position     smallint NOT NULL,
  condition_id uuid REFERENCES giv.conditions(id),
  is_other     boolean NOT NULL DEFAULT false,
  UNIQUE (question_id, code)
);
CREATE TABLE giv.survey_responses (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  survey_definition_id uuid NOT NULL REFERENCES giv.survey_definitions(id),
  user_id              uuid NOT NULL REFERENCES giv.users(id),
  circle_id            uuid REFERENCES giv.care_circles(id),
  status               text NOT NULL DEFAULT 'in_progress' CHECK (status IN ('in_progress','completed','skipped')),
  started_at           timestamptz NOT NULL DEFAULT now(),
  completed_at         timestamptz,
  updated_at           timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX survey_responses_user_idx ON giv.survey_responses (user_id, survey_definition_id);
CREATE TABLE giv.survey_answers (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  response_id  uuid NOT NULL REFERENCES giv.survey_responses(id),
  question_id  uuid NOT NULL REFERENCES giv.survey_questions(id),
  option_id    uuid REFERENCES giv.survey_question_options(id),
  value_text   text,
  value_number numeric,
  skipped      boolean NOT NULL DEFAULT false,
  answered_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX survey_answers_response_idx ON giv.survey_answers (response_id);
CREATE UNIQUE INDEX survey_answers_single_uq ON giv.survey_answers (response_id, question_id) WHERE option_id IS NULL;
CREATE UNIQUE INDEX survey_answers_option_uq ON giv.survey_answers (response_id, question_id, option_id) WHERE option_id IS NOT NULL;

-- The caregiver's own answers, saved once and reused across the app (and on the Member Card in Phase 2).
CREATE TABLE giv.caregiver_profiles (
  user_id             uuid PRIMARY KEY REFERENCES giv.users(id),
  caregiving_since    date,
  hours_per_week      smallint,
  living_situation    text,
  primary_relationship text,
  about               text,
  member_card         jsonb NOT NULL DEFAULT '{}'::jsonb,
  source_response_id  uuid REFERENCES giv.survey_responses(id),
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now()
);

-- ============================== Configuration ==============================

-- Versioned key/value configuration (welcome screen copy, visible tabs, refill reminder days and so on).
CREATE TABLE giv.app_config_entries (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  config_key     text NOT NULL,
  version        integer NOT NULL,
  value          jsonb NOT NULL,
  description    text,
  effective_from timestamptz NOT NULL DEFAULT now(),
  effective_to   timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now(),
  UNIQUE (config_key, version)
);
CREATE TABLE giv.feature_flags (
  flag_key        text PRIMARY KEY,
  description     text,
  enabled         boolean NOT NULL DEFAULT false,
  platforms       text[] NOT NULL DEFAULT ARRAY['ios','android'],
  min_app_version text,
  rollout         jsonb NOT NULL DEFAULT '{}'::jsonb,
  updated_at      timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE giv.feature_flag_overrides (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  flag_key   text NOT NULL REFERENCES giv.feature_flags(flag_key),
  user_id    uuid REFERENCES giv.users(id),
  circle_id  uuid REFERENCES giv.care_circles(id),
  enabled    boolean NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (user_id IS NOT NULL OR circle_id IS NOT NULL)
);
CREATE INDEX feature_flag_overrides_user_idx ON giv.feature_flag_overrides (user_id) WHERE user_id IS NOT NULL;
CREATE INDEX feature_flag_overrides_circle_idx ON giv.feature_flag_overrides (circle_id) WHERE circle_id IS NOT NULL;

-- ============================== Notifications (outbox) ==============================

CREATE TABLE giv.notification_templates (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code        text NOT NULL,
  channel     text NOT NULL CHECK (channel IN ('push','email','sms','in_app')),
  locale      text NOT NULL DEFAULT 'en-US',
  version     integer NOT NULL DEFAULT 1,
  subject     text,
  body        text NOT NULL,
  is_active   boolean NOT NULL DEFAULT true,
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (code, channel, locale, version)
);

-- Transactional outbox: the row is written in the same transaction as the business change,
-- and a worker (giv_service) relays it to APNs / FCM / Azure Communication Services.
CREATE TABLE giv.notification_outbox (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id          uuid REFERENCES giv.care_circles(id),
  recipient_user_id  uuid REFERENCES giv.users(id),
  recipient_email    citext,
  channel            text NOT NULL CHECK (channel IN ('push','email','sms','in_app')),
  category           text NOT NULL,
  template_code      text NOT NULL,
  payload            jsonb NOT NULL DEFAULT '{}'::jsonb,
  source_table       text,
  source_id          uuid,
  dedupe_key         text NOT NULL UNIQUE,
  priority           smallint NOT NULL DEFAULT 5,
  scheduled_for      timestamptz NOT NULL DEFAULT now(),
  status             text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','processing','sent','failed','cancelled','suppressed')),
  attempts           integer NOT NULL DEFAULT 0,
  next_attempt_at    timestamptz,
  locked_by          text,
  locked_at          timestamptz,
  sent_at            timestamptz,
  last_error         text,
  created_at         timestamptz NOT NULL DEFAULT now(),
  CHECK (recipient_user_id IS NOT NULL OR recipient_email IS NOT NULL)
);
CREATE INDEX notification_outbox_due_idx ON giv.notification_outbox (scheduled_for, priority) WHERE status IN ('pending','failed');
CREATE INDEX notification_outbox_user_idx ON giv.notification_outbox (recipient_user_id, created_at DESC);
CREATE INDEX notification_outbox_source_idx ON giv.notification_outbox (source_table, source_id);

CREATE TABLE giv.notification_deliveries (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  outbox_id           uuid NOT NULL REFERENCES giv.notification_outbox(id),
  device_id           uuid REFERENCES giv.user_devices(id),
  channel             text NOT NULL,
  provider            text NOT NULL CHECK (provider IN ('apns','fcm','acs_email','acs_sms','in_app')),
  provider_message_id text,
  status              text NOT NULL CHECK (status IN ('accepted','delivered','bounced','rejected','token_invalid','error')),
  response_code       text,
  error_detail        text,
  attempted_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX notification_deliveries_outbox_idx ON giv.notification_deliveries (outbox_id);
CREATE INDEX notification_deliveries_device_idx ON giv.notification_deliveries (device_id) WHERE device_id IS NOT NULL;

-- ============================== Audit ==============================

-- Who read or changed PHI. Append-only; partitioned by month so old months can be archived or dropped by policy.
-- changed_fields holds column names only, never the values.
CREATE TABLE giv.audit_log (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  occurred_at        timestamptz NOT NULL DEFAULT now(),
  actor_user_id      uuid,
  actor_kind         text NOT NULL DEFAULT 'user' CHECK (actor_kind IN ('user','service','staff','system')),
  circle_id          uuid,
  care_recipient_id  uuid,
  action             text NOT NULL CHECK (action IN ('read','list','create','update','delete','export','share','login','permission_change','consent_change')),
  entity_table       text NOT NULL,
  entity_id          uuid,
  contains_phi       boolean NOT NULL DEFAULT true,
  changed_fields     text[],
  reason             text,
  request_id         text,
  ip_address         inet,
  app_version        text,
  PRIMARY KEY (id, occurred_at)
) PARTITION BY RANGE (occurred_at);
CREATE TABLE giv.audit_log_default PARTITION OF giv.audit_log DEFAULT;
CREATE INDEX audit_log_circle_idx ON giv.audit_log (circle_id, occurred_at DESC);
CREATE INDEX audit_log_actor_idx ON giv.audit_log (actor_user_id, occurred_at DESC);
CREATE INDEX audit_log_entity_idx ON giv.audit_log (entity_table, entity_id, occurred_at DESC);

-- Creates the monthly partition for a partitioned table if it does not exist yet (called by a scheduled job).
CREATE OR REPLACE FUNCTION giv.ensure_month_partition(parent regclass, month_start date) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  rel  text := (SELECT relname FROM pg_class WHERE oid = parent);
  part text := format('%s_%s', rel, to_char(month_start, 'YYYY_MM'));
BEGIN
  IF to_regclass('giv.' || quote_ident(part)) IS NULL THEN
    EXECUTE format('CREATE TABLE giv.%I PARTITION OF %s FOR VALUES FROM (%L) TO (%L)',
                   part, parent, date_trunc('month', month_start)::date, (date_trunc('month', month_start) + interval '1 month')::date);
  END IF;
END $$;

-- Row-change audit trigger for PHI tables. Reads are written to audit_log by the API; pgaudit covers the server level.
CREATE OR REPLACE FUNCTION giv.audit_row_change() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = giv, pg_temp AS $$
DECLARE
  rec      jsonb := to_jsonb(COALESCE(NEW, OLD));
  fields   text[];
BEGIN
  IF TG_OP = 'UPDATE' THEN
    SELECT array_agg(n.key ORDER BY n.key) INTO fields
    FROM jsonb_each(to_jsonb(NEW)) n
    WHERE n.value IS DISTINCT FROM (to_jsonb(OLD) -> n.key) AND n.key <> 'updated_at';
    IF fields IS NULL THEN RETURN NEW; END IF;
  END IF;
  INSERT INTO giv.audit_log (actor_user_id, actor_kind, circle_id, care_recipient_id, action, entity_table, entity_id, changed_fields)
  VALUES (giv.current_user_id(),
          CASE WHEN giv.current_user_id() IS NULL THEN 'service' ELSE 'user' END,
          NULLIF(rec ->> 'circle_id', '')::uuid,
          NULLIF(rec ->> 'care_recipient_id', '')::uuid,
          CASE TG_OP WHEN 'INSERT' THEN 'create' WHEN 'UPDATE' THEN 'update' ELSE 'delete' END,
          TG_TABLE_NAME,
          NULLIF(rec ->> 'id', '')::uuid,
          fields);
  RETURN COALESCE(NEW, OLD);
END $$;

-- ============================== Reference data (configuration, not user data) ==============================

INSERT INTO giv.circle_roles (code, label, is_caregiver, rank, available_phase) VALUES
  ('primary_caregiver',   'Primary caregiver',   true,  1, 'phase_1'),
  ('secondary_caregiver', 'Secondary caregiver', true,  2, 'phase_1'),
  ('tertiary_caregiver',  'Tertiary caregiver',  true,  3, 'phase_1'),
  ('care_recipient',      'Person cared for',    false, 4, 'phase_2'),
  ('clinician',           'Doctor or nurse',     false, 5, 'phase_2'),
  ('aide',                'Aide',                false, 6, 'phase_2');

INSERT INTO giv.permissions (code, label, category) VALUES
  ('circle.view',          'See the Care Circle and the person cared for', 'circle'),
  ('circle.edit_profile',  'Edit the profile of the person cared for',     'circle'),
  ('circle.manage_members','Invite, remove and set permissions',           'circle'),
  ('medications.view',     'See medications and doses',                    'medications'),
  ('medications.edit',     'Add, edit and delete medications; mark doses', 'medications'),
  ('schedule.view',        'See My Day and the calendar',                  'schedule'),
  ('schedule.edit',        'Add, edit and cancel schedule items',          'schedule'),
  ('messages.use',         'Use Care Circle messaging',                    'messaging'),
  ('contacts.view',        'See caregivers and care team contacts',        'contacts'),
  ('contacts.edit',        'Edit care team contacts',                      'contacts'),
  ('recipient_checkins.view','See check-ins about the person cared for',   'checkins'),
  ('health.view',          'See health readings of the person cared for',  'health'),
  ('highlights.view',      'See highlights for the person cared for',      'highlights');

-- Default assumption (open client questions on who may edit and what invited caregivers see):
-- the primary caregiver has everything; other caregivers can view and message; edits are granted per membership.
INSERT INTO giv.role_default_permissions (role_code, permission_code)
SELECT 'primary_caregiver', code FROM giv.permissions;
INSERT INTO giv.role_default_permissions (role_code, permission_code)
SELECT r.code, p.code FROM giv.circle_roles r CROSS JOIN giv.permissions p
WHERE r.code IN ('secondary_caregiver','tertiary_caregiver')
  AND p.code IN ('circle.view','medications.view','schedule.view','messages.use','contacts.view');

-- Conditions list from the prototype (nine entries including Other). Awaiting the client's final list.
INSERT INTO giv.conditions (code, label, sort_order, is_other) VALUES
  ('dementia_alzheimers',   'Dementia / Alzheimer''s',  1, false),
  ('physical_disability',   'Physical disability',      2, false),
  ('chronic_illness',       'Chronic illness',          3, false),
  ('cancer',                'Cancer',                   4, false),
  ('mental_health',         'Mental health condition',  5, false),
  ('post_surgery_recovery', 'Post-surgery recovery',    6, false),
  ('age_related_decline',   'Age-related decline',      7, false),
  ('developmental_disability','Developmental disability', 8, false),
  ('other',                 'Other',                    9, true);

-- ============================== Access helpers used by row-level security ==============================
-- SECURITY DEFINER so a policy on one table can look up memberships without recursing into the policies on circle_memberships.

CREATE OR REPLACE FUNCTION giv.is_circle_member(p_circle uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = giv, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1 FROM giv.circle_memberships m
    WHERE m.circle_id = p_circle AND m.user_id = giv.current_user_id()
      AND m.status = 'active' AND m.deleted_at IS NULL)
$$;

-- Effective permission = per-membership override if there is one, otherwise the default of the role.
CREATE OR REPLACE FUNCTION giv.has_circle_permission(p_circle uuid, p_permission text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = giv, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1 FROM giv.circle_memberships m
    WHERE m.circle_id = p_circle AND m.user_id = giv.current_user_id()
      AND m.status = 'active' AND m.deleted_at IS NULL
      AND COALESCE(
            (SELECT mp.effect = 'allow' FROM giv.membership_permissions mp
              WHERE mp.membership_id = m.id AND mp.permission_code = p_permission),
            EXISTS (SELECT 1 FROM giv.role_default_permissions d
                     WHERE d.role_code = m.role_code AND d.permission_code = p_permission)))
$$;

-- True when the signed-in user and p_user are active members of at least one common circle.
CREATE OR REPLACE FUNCTION giv.shares_circle_with(p_user uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = giv, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1 FROM giv.circle_memberships a
    JOIN giv.circle_memberships b ON b.circle_id = a.circle_id
    WHERE a.user_id = giv.current_user_id() AND b.user_id = p_user
      AND a.status = 'active' AND a.deleted_at IS NULL
      AND b.status = 'active' AND b.deleted_at IS NULL)
$$;

-- True when the signed-in user may see this care recipient (member of the recipient's circle, or is the recipient).
CREATE OR REPLACE FUNCTION giv.can_see_recipient(p_recipient uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = giv, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM giv.care_circles c
                  WHERE c.care_recipient_id = p_recipient AND giv.is_circle_member(c.id))
      OR EXISTS (SELECT 1 FROM giv.care_recipients r
                  WHERE r.id = p_recipient AND (r.user_id = giv.current_user_id() OR r.created_by = giv.current_user_id()))
$$;

-- True while a circle has no members yet (lets its creator add themself as the first, primary caregiver).
CREATE OR REPLACE FUNCTION giv.circle_has_no_members(p_circle uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = giv, pg_temp AS $$
  SELECT NOT EXISTS (SELECT 1 FROM giv.circle_memberships m WHERE m.circle_id = p_circle)
$$;

-- Adds the updated_at trigger (when the column exists) and, for PHI tables, the audit trigger.
CREATE OR REPLACE FUNCTION giv.attach_standard_triggers(p_table text, p_audit boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns
              WHERE table_schema = 'giv' AND table_name = p_table AND column_name = 'updated_at') THEN
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE ON giv.%I FOR EACH ROW EXECUTE FUNCTION giv.touch_updated_at()',
                   p_table || '_touch', p_table);
  END IF;
  IF p_audit THEN
    EXECUTE format('CREATE TRIGGER %I AFTER INSERT OR UPDATE OR DELETE ON giv.%I FOR EACH ROW EXECUTE FUNCTION giv.audit_row_change()',
                   p_table || '_audit', p_table);
  END IF;
END $$;

SELECT giv.attach_standard_triggers(t, a) FROM (VALUES
  ('users', true), ('user_devices', false), ('care_recipients', true), ('care_circles', true),
  ('circle_memberships', true), ('circle_invitations', true), ('care_recipient_conditions', true),
  ('survey_responses', true), ('survey_answers', true), ('caregiver_profiles', true),
  ('consent_records', true), ('account_deletion_requests', true), ('membership_permissions', true),
  ('feature_flags', false), ('user_settings', false)
) AS x(t, a);
-- giv database · Version 1.0 · 21 Dec 2026
-- 002_sprint2.sql : Sprint 2 (4 – 17 Jan) – medications, My Day and calendar, messaging, phone notifications.
-- Additive only: new tables, indexes, functions and reference rows. Nothing from Sprint 1 is renamed, dropped or retyped.

-- ============================== Care team contacts ==============================
-- People around the person cared for who are not (yet) app users: doctor, nurse, pharmacy, neighbour.
-- linked_user_id is filled if the contact later gets a login (Phase 2), so history is kept.
CREATE TABLE giv.care_contacts (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id        uuid NOT NULL REFERENCES giv.care_circles(id),
  linked_user_id   uuid REFERENCES giv.users(id),
  full_name        text NOT NULL,
  contact_type     text NOT NULL DEFAULT 'other' CHECK (contact_type IN ('family','friend','doctor','nurse','aide','pharmacy','clinic','other')),
  role_label       text,
  organisation     text,
  email            citext,
  phone            text,
  notes            text,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  created_by       uuid REFERENCES giv.users(id),
  updated_by       uuid REFERENCES giv.users(id),
  deleted_at       timestamptz
);
CREATE INDEX care_contacts_circle_idx ON giv.care_contacts (circle_id) WHERE deleted_at IS NULL;
CREATE INDEX care_contacts_name_trgm ON giv.care_contacts USING gin (full_name gin_trgm_ops);

-- ============================== Medications ==============================
CREATE TABLE giv.medications (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id            uuid NOT NULL REFERENCES giv.care_circles(id),
  care_recipient_id    uuid NOT NULL REFERENCES giv.care_recipients(id),
  name                 text NOT NULL,
  purpose              text,
  strength             text,
  form                 text,
  dose_amount          text,
  route                text,
  instructions         text,
  prescribed_on        date,
  prescriber_contact_id uuid REFERENCES giv.care_contacts(id),
  prescriber_name      text,
  rx_number            text,
  start_date           date,
  end_date             date,
  status               text NOT NULL DEFAULT 'active' CHECK (status IN ('active','paused','stopped')),
  last_filled_on       date,
  days_supply          integer,
  refills_remaining    integer,
  next_refill_due      date,
  needs_doctor_check   boolean NOT NULL DEFAULT false,
  photo_file_id        uuid REFERENCES giv.stored_files(id),
  coding_system        text,
  coding_code          text,
  source               text NOT NULL DEFAULT 'manual' CHECK (source IN ('manual','label_scan','pharmacy','sam')),
  notes                text,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now(),
  created_by           uuid REFERENCES giv.users(id),
  updated_by           uuid REFERENCES giv.users(id),
  deleted_at           timestamptz
);
CREATE INDEX medications_circle_idx ON giv.medications (circle_id) WHERE deleted_at IS NULL;
CREATE INDEX medications_refill_due_idx ON giv.medications (next_refill_due) WHERE deleted_at IS NULL AND status = 'active';

-- When a medication is due. Local times plus an IANA time zone, so reminders stay at 8:00 across daylight-saving changes.
-- rrule holds an RFC 5545 recurrence rule for anything beyond "every day at these times".
CREATE TABLE giv.medication_schedules (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  medication_id  uuid NOT NULL REFERENCES giv.medications(id),
  circle_id      uuid NOT NULL REFERENCES giv.care_circles(id),
  frequency_label text,
  times_of_day   time[] NOT NULL DEFAULT '{}',
  rrule          text NOT NULL DEFAULT 'FREQ=DAILY',
  time_zone      text NOT NULL,
  as_needed      boolean NOT NULL DEFAULT false,
  starts_on      date NOT NULL DEFAULT CURRENT_DATE,
  ends_on        date,
  is_active      boolean NOT NULL DEFAULT true,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  created_by     uuid REFERENCES giv.users(id),
  updated_by     uuid REFERENCES giv.users(id)
);
CREATE INDEX medication_schedules_med_idx ON giv.medication_schedules (medication_id) WHERE is_active;

-- One row per dose that was due. Rows are materialised a few days ahead by a worker; status is updated when the caregiver ticks it.
CREATE TABLE giv.dose_events (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id      uuid NOT NULL REFERENCES giv.care_circles(id),
  medication_id  uuid NOT NULL REFERENCES giv.medications(id),
  schedule_id    uuid REFERENCES giv.medication_schedules(id),
  scheduled_for  timestamptz NOT NULL,
  local_date     date NOT NULL,
  status         text NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled','given','missed','skipped')),
  status_source  text NOT NULL DEFAULT 'system' CHECK (status_source IN ('system','caregiver','care_recipient','automatic')),
  recorded_by    uuid REFERENCES giv.users(id),
  recorded_at    timestamptz,
  note           text,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX dose_events_slot_uq ON giv.dose_events (medication_id, scheduled_for);
CREATE INDEX dose_events_circle_day_idx ON giv.dose_events (circle_id, local_date);
CREATE INDEX dose_events_open_idx ON giv.dose_events (scheduled_for) WHERE status = 'scheduled';

CREATE TABLE giv.medication_refills (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id         uuid NOT NULL REFERENCES giv.care_circles(id),
  medication_id     uuid NOT NULL REFERENCES giv.medications(id),
  filled_on         date NOT NULL,
  quantity          numeric,
  days_supply       integer,
  refills_remaining_after integer,
  pharmacy_contact_id uuid REFERENCES giv.care_contacts(id),
  source            text NOT NULL DEFAULT 'manual' CHECK (source IN ('manual','pharmacy')),
  note              text,
  created_at        timestamptz NOT NULL DEFAULT now(),
  created_by        uuid REFERENCES giv.users(id)
);
CREATE INDEX medication_refills_med_idx ON giv.medication_refills (medication_id, filled_on DESC);

-- ============================== My Day & calendar ==============================
-- Item types are data (Quick Add types today; more later without a schema change).
CREATE TABLE giv.schedule_item_types (
  code        text PRIMARY KEY,
  label       text NOT NULL,
  my_day_section text NOT NULL,
  can_complete boolean NOT NULL DEFAULT true,
  sort_order  smallint NOT NULL DEFAULT 0,
  is_active   boolean NOT NULL DEFAULT true
);
INSERT INTO giv.schedule_item_types (code, label, my_day_section, can_complete, sort_order) VALUES
  ('medication',     'Medication',     'medications',  true, 1),
  ('appointment',    'Appointment',    'appointments', true, 2),
  ('task',           'Task',           'tasks',        true, 3),
  ('transportation', 'Transportation', 'appointments', true, 4),
  ('check_in',       'Check-in',       'tasks',        true, 5),
  ('visit',          'Visit',          'appointments', true, 6),
  ('custom',         'Custom',         'other',        true, 7),
  ('errand',         'Errand',         'tasks',        true, 8),
  ('personal',       'Personal',       'other',        true, 9),
  ('reminder',       'Reminder',       'other',        true, 10);

-- Everything on My Day and the calendar that is not a dose: appointments, tasks, errands, personal items.
-- Recurring items keep an RFC 5545 RRULE on the parent; a changed or cancelled occurrence is a child row
-- (recurrence_parent_id + original_starts_at), which is also how external calendars represent exceptions.
CREATE TABLE giv.schedule_items (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id            uuid REFERENCES giv.care_circles(id),
  care_recipient_id    uuid REFERENCES giv.care_recipients(id),
  owner_user_id        uuid NOT NULL REFERENCES giv.users(id),
  visibility           text NOT NULL DEFAULT 'circle' CHECK (visibility IN ('circle','private')),
  item_type            text NOT NULL REFERENCES giv.schedule_item_types(code),
  title                text NOT NULL,
  description          text,
  location             text,
  starts_at            timestamptz,
  ends_at              timestamptz,
  all_day              boolean NOT NULL DEFAULT false,
  local_date           date,
  time_zone            text NOT NULL,
  status               text NOT NULL DEFAULT 'planned' CHECK (status IN ('planned','confirmed','done','cancelled','missed','overdue')),
  rrule                text,
  recurrence_ends_at   timestamptz,
  recurrence_parent_id uuid REFERENCES giv.schedule_items(id),
  original_starts_at   timestamptz,
  medication_id        uuid REFERENCES giv.medications(id),
  contact_id           uuid REFERENCES giv.care_contacts(id),
  source               text NOT NULL DEFAULT 'app' CHECK (source IN ('app','quick_add','sam','highlight','external_calendar','system')),
  completed_at         timestamptz,
  completed_by         uuid REFERENCES giv.users(id),
  cancelled_at         timestamptz,
  cancelled_by         uuid REFERENCES giv.users(id),
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now(),
  created_by           uuid REFERENCES giv.users(id),
  updated_by           uuid REFERENCES giv.users(id),
  deleted_at           timestamptz,
  CHECK (circle_id IS NOT NULL OR visibility = 'private'),
  CHECK (ends_at IS NULL OR starts_at IS NULL OR ends_at >= starts_at)
);
CREATE INDEX schedule_items_circle_time_idx ON giv.schedule_items (circle_id, starts_at) WHERE deleted_at IS NULL;
CREATE INDEX schedule_items_circle_day_idx ON giv.schedule_items (circle_id, local_date) WHERE deleted_at IS NULL;
CREATE INDEX schedule_items_owner_idx ON giv.schedule_items (owner_user_id, starts_at) WHERE deleted_at IS NULL;
CREATE INDEX schedule_items_parent_idx ON giv.schedule_items (recurrence_parent_id) WHERE recurrence_parent_id IS NOT NULL;
CREATE INDEX schedule_items_open_idx ON giv.schedule_items (starts_at) WHERE status IN ('planned','confirmed') AND deleted_at IS NULL;

CREATE TABLE giv.schedule_item_status_history (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  item_id      uuid NOT NULL REFERENCES giv.schedule_items(id),
  circle_id    uuid REFERENCES giv.care_circles(id),
  from_status  text,
  to_status    text NOT NULL,
  changed_by   uuid REFERENCES giv.users(id),
  change_source text NOT NULL DEFAULT 'user' CHECK (change_source IN ('user','automatic','sam','sync')),
  changed_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX schedule_item_status_history_item_idx ON giv.schedule_item_status_history (item_id, changed_at);

-- ============================== Messaging ==============================
CREATE TABLE giv.message_threads (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id        uuid REFERENCES giv.care_circles(id),
  thread_type      text NOT NULL CHECK (thread_type IN ('direct','group','care_team')),
  title            text,
  direct_key       text,
  last_message_at  timestamptz,
  last_message_preview text,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  created_by       uuid REFERENCES giv.users(id),
  deleted_at       timestamptz
);
-- direct_key = the two user ids in order, so there is only ever one direct thread per pair.
CREATE UNIQUE INDEX message_threads_direct_uq ON giv.message_threads (direct_key) WHERE direct_key IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX message_threads_circle_idx ON giv.message_threads (circle_id, last_message_at DESC);

CREATE TABLE giv.thread_participants (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  thread_id            uuid NOT NULL REFERENCES giv.message_threads(id),
  user_id              uuid NOT NULL REFERENCES giv.users(id),
  role                 text NOT NULL DEFAULT 'member' CHECK (role IN ('owner','member')),
  joined_at            timestamptz NOT NULL DEFAULT now(),
  left_at              timestamptz,
  added_by             uuid REFERENCES giv.users(id),
  last_read_message_id uuid,
  last_read_at         timestamptz,
  unread_count         integer NOT NULL DEFAULT 0,
  muted_until          timestamptz,
  UNIQUE (thread_id, user_id)
);
CREATE INDEX thread_participants_user_idx ON giv.thread_participants (user_id) WHERE left_at IS NULL;

CREATE TABLE giv.messages (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  thread_id          uuid NOT NULL REFERENCES giv.message_threads(id),
  sender_user_id     uuid NOT NULL REFERENCES giv.users(id),
  kind               text NOT NULL DEFAULT 'text' CHECK (kind IN ('text','voice_note','attachment','system','call')),
  body               text,
  reply_to_message_id uuid REFERENCES giv.messages(id),
  client_message_id  uuid NOT NULL,
  sent_at            timestamptz NOT NULL DEFAULT now(),
  edited_at          timestamptz,
  deleted_at         timestamptz,
  UNIQUE (sender_user_id, client_message_id)
);
CREATE INDEX messages_thread_idx ON giv.messages (thread_id, sent_at DESC);
ALTER TABLE giv.thread_participants ADD CONSTRAINT thread_participants_last_read_fk FOREIGN KEY (last_read_message_id) REFERENCES giv.messages(id);

CREATE TABLE giv.message_receipts (
  message_id   uuid NOT NULL REFERENCES giv.messages(id),
  user_id      uuid NOT NULL REFERENCES giv.users(id),
  delivered_at timestamptz,
  read_at      timestamptz,
  PRIMARY KEY (message_id, user_id)
);
CREATE INDEX message_receipts_user_idx ON giv.message_receipts (user_id, read_at);

CREATE OR REPLACE FUNCTION giv.is_thread_participant(p_thread uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = giv, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM giv.thread_participants p
                  WHERE p.thread_id = p_thread AND p.user_id = giv.current_user_id() AND p.left_at IS NULL)
$$;

-- ============================== Notification preferences ==============================
-- Created now so every reminder already checks them; the settings screen arrives in Phase 2.
CREATE TABLE giv.notification_categories (
  code             text PRIMARY KEY,
  label            text NOT NULL,
  default_push     boolean NOT NULL DEFAULT true,
  default_email    boolean NOT NULL DEFAULT false,
  bypass_quiet_hours boolean NOT NULL DEFAULT false,
  sort_order       smallint NOT NULL DEFAULT 0
);
INSERT INTO giv.notification_categories (code, label, default_push, default_email, bypass_quiet_hours, sort_order) VALUES
  ('account_invite',  'Care Circle invitation',      false, true,  true,  1),
  ('dose_reminder',   'Medication time',             true,  false, true,  2),
  ('refill_reminder', 'Refill due or overdue',       true,  false, false, 3),
  ('new_message',     'New message',                 true,  false, false, 4),
  ('event_invite',    'Invitation to an item',       true,  true,  false, 5),
  ('event_heads_up',  'Heads-up about an item',      true,  true,  false, 6),
  ('personal_reminder','Personal reminder',          true,  false, false, 7),
  ('daily_summary',   'Sam''s daily summary',        true,  false, false, 8),
  ('self_care_nudge', 'Self-care nudge',             true,  false, false, 9),
  ('community',       'Community activity',          true,  false, false, 10),
  ('account',         'Account and security',        true,  true,  true,  11);

CREATE TABLE giv.notification_preferences (
  user_id        uuid NOT NULL REFERENCES giv.users(id),
  category_code  text NOT NULL REFERENCES giv.notification_categories(code),
  push_enabled   boolean NOT NULL DEFAULT true,
  email_enabled  boolean NOT NULL DEFAULT false,
  updated_at     timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, category_code)
);
CREATE TABLE giv.notification_settings (
  user_id            uuid PRIMARY KEY REFERENCES giv.users(id),
  quiet_hours_enabled boolean NOT NULL DEFAULT false,
  quiet_start_local  time,
  quiet_end_local    time,
  time_zone          text,
  paused_until       timestamptz,
  updated_at         timestamptz NOT NULL DEFAULT now()
);

INSERT INTO giv.permissions (code, label, category) VALUES
  ('doses.record', 'Mark doses as given, missed or skipped', 'medications');
INSERT INTO giv.role_default_permissions (role_code, permission_code) VALUES ('primary_caregiver', 'doses.record');

SELECT giv.attach_standard_triggers(t, a) FROM (VALUES
  ('care_contacts', true), ('medications', true), ('medication_schedules', true), ('dose_events', true),
  ('medication_refills', true), ('schedule_items', true), ('message_threads', false),
  ('notification_preferences', false), ('notification_settings', false)
) AS x(t, a);
-- giv database · Version 1.0 · 21 Dec 2026
-- 003_sprint3.sql : Sprint 3 (18 – 31 Jan) – daily check-in and Wellbeing, Sam chat with safety limits,
-- invite / heads-up, phone calendar, monitoring. Additive only.

-- ============================== Invite or heads-up ==============================
CREATE TABLE giv.schedule_item_participants (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  item_id       uuid NOT NULL REFERENCES giv.schedule_items(id),
  circle_id     uuid REFERENCES giv.care_circles(id),
  user_id       uuid REFERENCES giv.users(id),
  contact_id    uuid REFERENCES giv.care_contacts(id),
  mode          text NOT NULL CHECK (mode IN ('invite','heads_up')),
  response      text NOT NULL DEFAULT 'none' CHECK (response IN ('none','going','declined','tentative')),
  notified_at   timestamptz,
  responded_at  timestamptz,
  created_at    timestamptz NOT NULL DEFAULT now(),
  created_by    uuid REFERENCES giv.users(id),
  removed_at    timestamptz,
  CHECK ((user_id IS NOT NULL) <> (contact_id IS NOT NULL))
);
CREATE UNIQUE INDEX schedule_item_participants_user_uq ON giv.schedule_item_participants (item_id, user_id) WHERE user_id IS NOT NULL AND removed_at IS NULL;
CREATE UNIQUE INDEX schedule_item_participants_contact_uq ON giv.schedule_item_participants (item_id, contact_id) WHERE contact_id IS NOT NULL AND removed_at IS NULL;
CREATE INDEX schedule_item_participants_user_idx ON giv.schedule_item_participants (user_id) WHERE user_id IS NOT NULL;

-- ============================== External calendars ==============================
-- One row per connected calendar account. Sprint 3 uses provider 'apple_eventkit' (on the phone, no token).
-- For Google (Phase 2) the OAuth tokens live in Azure Key Vault; only the secret's reference is stored here.
CREATE TABLE giv.calendar_connections (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id            uuid NOT NULL REFERENCES giv.users(id),
  provider           text NOT NULL CHECK (provider IN ('apple_eventkit','google','microsoft')),
  device_id          uuid REFERENCES giv.user_devices(id),
  external_account_label text,
  key_vault_secret_ref text,
  scopes             text[],
  status             text NOT NULL DEFAULT 'connected' CHECK (status IN ('connected','needs_reauth','disconnected','error')),
  connected_at       timestamptz NOT NULL DEFAULT now(),
  disconnected_at    timestamptz,
  last_synced_at     timestamptz,
  last_error         text,
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX calendar_connections_user_idx ON giv.calendar_connections (user_id);

CREATE TABLE giv.external_calendars (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  connection_id       uuid NOT NULL REFERENCES giv.calendar_connections(id),
  user_id             uuid NOT NULL REFERENCES giv.users(id),
  external_calendar_id text NOT NULL,
  name                text,
  sync_direction      text NOT NULL DEFAULT 'push' CHECK (sync_direction IN ('push','pull','both','off')),
  sync_token          text,
  full_sync_required  boolean NOT NULL DEFAULT false,
  last_synced_at      timestamptz,
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now(),
  UNIQUE (connection_id, external_calendar_id)
);

-- Maps a giv item to its copy in an external calendar. The unique keys make every sync step idempotent.
CREATE TABLE giv.calendar_sync_links (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  schedule_item_id     uuid NOT NULL REFERENCES giv.schedule_items(id),
  external_calendar_id uuid NOT NULL REFERENCES giv.external_calendars(id),
  user_id              uuid NOT NULL REFERENCES giv.users(id),
  external_event_id    text NOT NULL,
  external_etag        text,
  last_pushed_hash     bytea,
  sync_status          text NOT NULL DEFAULT 'synced' CHECK (sync_status IN ('pending','synced','error','deleted')),
  last_synced_at       timestamptz,
  last_error           text,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now(),
  UNIQUE (schedule_item_id, external_calendar_id),
  UNIQUE (external_calendar_id, external_event_id)
);

-- ============================== Daily check-in & Wellbeing ==============================
-- Versioned definitions: dials, labels and wording can change without touching history.
CREATE TABLE giv.checkin_definitions (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code         text NOT NULL,
  version      integer NOT NULL,
  subject      text NOT NULL DEFAULT 'self' CHECK (subject IN ('self','care_recipient')),
  title        text NOT NULL,
  status       text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','published','retired')),
  published_at timestamptz,
  created_at   timestamptz NOT NULL DEFAULT now(),
  UNIQUE (code, version)
);
CREATE TABLE giv.checkin_dimensions (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  definition_id  uuid NOT NULL REFERENCES giv.checkin_definitions(id),
  code           text NOT NULL,
  position       smallint NOT NULL,
  prompt         text NOT NULL,
  min_value      smallint NOT NULL DEFAULT 0,
  max_value      smallint NOT NULL DEFAULT 10,
  low_label      text,
  high_label     text,
  higher_is_better boolean NOT NULL DEFAULT true,
  value_labels   jsonb NOT NULL DEFAULT '[]'::jsonb,
  sam_card_threshold smallint,
  UNIQUE (definition_id, code),
  UNIQUE (definition_id, position)
);
CREATE TABLE giv.checkins (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         uuid NOT NULL REFERENCES giv.users(id),
  definition_id   uuid NOT NULL REFERENCES giv.checkin_definitions(id),
  subject         text NOT NULL DEFAULT 'self' CHECK (subject IN ('self','care_recipient')),
  circle_id       uuid REFERENCES giv.care_circles(id),
  care_recipient_id uuid REFERENCES giv.care_recipients(id),
  local_date      date NOT NULL,
  time_zone       text NOT NULL,
  status          text NOT NULL DEFAULT 'completed' CHECK (status IN ('in_progress','completed','skipped')),
  support_note    text,
  sam_card_shown  boolean NOT NULL DEFAULT false,
  completed_at    timestamptz,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CHECK (subject = 'self' OR circle_id IS NOT NULL)
);
-- One check-in per day about yourself, and one per day per person cared for.
CREATE UNIQUE INDEX checkins_self_daily_uq ON giv.checkins (user_id, local_date) WHERE subject = 'self';
CREATE UNIQUE INDEX checkins_recipient_daily_uq ON giv.checkins (user_id, circle_id, local_date) WHERE subject = 'care_recipient';
CREATE INDEX checkins_circle_idx ON giv.checkins (circle_id, local_date) WHERE circle_id IS NOT NULL;

CREATE TABLE giv.checkin_answers (
  checkin_id    uuid NOT NULL REFERENCES giv.checkins(id),
  dimension_id  uuid NOT NULL REFERENCES giv.checkin_dimensions(id),
  value         smallint NOT NULL,
  skipped       boolean NOT NULL DEFAULT false,
  PRIMARY KEY (checkin_id, dimension_id)
);

-- Versioned scoring: the formula, the window and the bands are rows, so the client can change them without a release.
CREATE TABLE giv.scoring_rule_sets (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code           text NOT NULL,
  version        integer NOT NULL,
  description    text,
  formula        jsonb NOT NULL,
  window_checkins smallint NOT NULL DEFAULT 7,
  min_checkins   smallint NOT NULL DEFAULT 1,
  scale_max      smallint NOT NULL DEFAULT 100,
  status         text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','published','retired')),
  effective_from timestamptz NOT NULL DEFAULT now(),
  effective_to   timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now(),
  UNIQUE (code, version)
);
CREATE TABLE giv.score_bands (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  rule_set_id  uuid NOT NULL REFERENCES giv.scoring_rule_sets(id),
  code         text NOT NULL,
  label        text NOT NULL,
  min_score    numeric NOT NULL,
  message      text,
  color_token  text,
  UNIQUE (rule_set_id, code),
  UNIQUE (rule_set_id, min_score)
);
CREATE TABLE giv.wellbeing_scores (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid NOT NULL REFERENCES giv.users(id),
  local_date     date NOT NULL,
  rule_set_id    uuid NOT NULL REFERENCES giv.scoring_rule_sets(id),
  score          numeric NOT NULL,
  band_code      text NOT NULL,
  checkins_used  smallint NOT NULL,
  dimension_averages jsonb NOT NULL DEFAULT '{}'::jsonb,
  computed_at    timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, local_date, rule_set_id)
);
CREATE TABLE giv.user_streaks (
  user_id        uuid NOT NULL REFERENCES giv.users(id),
  streak_type    text NOT NULL CHECK (streak_type IN ('daily_checkin','journal','me_time')),
  current_length integer NOT NULL DEFAULT 0,
  longest_length integer NOT NULL DEFAULT 0,
  last_local_date date,
  updated_at     timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, streak_type)
);

-- ============================== Sam (AI companion) ==============================
-- Which model and prompt produced an answer. The model is not chosen yet, so nothing here names one.
CREATE TABLE giv.ai_model_configs (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  purpose       text NOT NULL CHECK (purpose IN ('chat','summary','embedding','speech_to_text','text_to_speech','label_scan','highlights')),
  provider      text NOT NULL,
  model_name    text NOT NULL,
  deployment_ref text,
  parameters    jsonb NOT NULL DEFAULT '{}'::jsonb,
  is_active     boolean NOT NULL DEFAULT false,
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE giv.sam_prompt_versions (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code        text NOT NULL,
  version     integer NOT NULL,
  content     text NOT NULL,
  safety_rules jsonb NOT NULL DEFAULT '[]'::jsonb,
  status      text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','published','retired')),
  published_at timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (code, version)
);
CREATE TABLE giv.sam_conversations (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id          uuid NOT NULL REFERENCES giv.users(id),
  circle_id        uuid REFERENCES giv.care_circles(id),
  entry_point      text NOT NULL DEFAULT 'chat' CHECK (entry_point IN ('chat','home_bar','my_day','checkin_card','highlights','notification')),
  context_date     date,
  title            text,
  status           text NOT NULL DEFAULT 'open' CHECK (status IN ('open','closed')),
  started_at       timestamptz NOT NULL DEFAULT now(),
  last_message_at  timestamptz,
  deleted_at       timestamptz
);
CREATE INDEX sam_conversations_user_idx ON giv.sam_conversations (user_id, last_message_at DESC) WHERE deleted_at IS NULL;

-- Only messages the user actually sent, and Sam's replies, are stored. Drafts and deleted text are never stored.
CREATE TABLE giv.sam_messages (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id  uuid NOT NULL REFERENCES giv.sam_conversations(id),
  user_id          uuid NOT NULL REFERENCES giv.users(id),
  role             text NOT NULL CHECK (role IN ('user','assistant','system_note')),
  content          text NOT NULL,
  input_mode       text NOT NULL DEFAULT 'text' CHECK (input_mode IN ('text','voice_transcript')),
  model_config_id  uuid REFERENCES giv.ai_model_configs(id),
  prompt_version_id uuid REFERENCES giv.sam_prompt_versions(id),
  prompt_tokens    integer,
  completion_tokens integer,
  latency_ms       integer,
  finish_reason    text,
  client_message_id uuid,
  created_at       timestamptz NOT NULL DEFAULT now(),
  deleted_at       timestamptz
);
CREATE INDEX sam_messages_conversation_idx ON giv.sam_messages (conversation_id, created_at);
CREATE UNIQUE INDEX sam_messages_client_uq ON giv.sam_messages (user_id, client_message_id) WHERE client_message_id IS NOT NULL;

-- When a safety limit fired (for example a dose question or an emergency phrase). Stores the category, not the text.
CREATE TABLE giv.sam_safety_events (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id          uuid NOT NULL REFERENCES giv.users(id),
  conversation_id  uuid REFERENCES giv.sam_conversations(id),
  message_id       uuid REFERENCES giv.sam_messages(id),
  stage            text NOT NULL CHECK (stage IN ('input','output','tool')),
  category         text NOT NULL CHECK (category IN ('emergency','diagnosis_request','dose_advice','self_harm','content_safety','prompt_attack','other')),
  severity         smallint,
  action_taken     text NOT NULL CHECK (action_taken IN ('allowed','redirected','blocked','escalation_message')),
  detector         text NOT NULL DEFAULT 'azure_content_safety',
  created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX sam_safety_events_user_idx ON giv.sam_safety_events (user_id, created_at DESC);

-- ============================== Monitoring ==============================
-- Background job runs (dose materialiser, outbox relay, sync). Errors themselves go to Application Insights.
CREATE TABLE giv.job_runs (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  job_name     text NOT NULL,
  started_at   timestamptz NOT NULL DEFAULT now(),
  finished_at  timestamptz,
  status       text NOT NULL DEFAULT 'running' CHECK (status IN ('running','succeeded','failed')),
  items_processed integer,
  error_summary text,
  trace_id     text
);
CREATE INDEX job_runs_name_idx ON giv.job_runs (job_name, started_at DESC);

-- ============================== Reference data ==============================
-- Check-in and scoring exactly as in the prototype, stored as configuration. Stress wording awaits the client's answer.
WITH d AS (
  INSERT INTO giv.checkin_definitions (code, version, subject, title, status, published_at)
  VALUES ('caregiver_daily', 1, 'self', 'Daily check-in', 'published', now()) RETURNING id)
INSERT INTO giv.checkin_dimensions (definition_id, code, position, prompt, low_label, high_label, higher_is_better, sam_card_threshold)
SELECT d.id, v.code, v.pos, v.prompt, v.lo, v.hi, true, v.thr FROM d, (VALUES
  ('rest',    1, 'How rested do you feel?',          'Exhausted',   'Well rested', NULL::smallint),
  ('stress',  2, 'How is your stress today?',        'Overwhelmed', 'Calm',        NULL::smallint),
  ('outlook', 3, 'How do you feel about the day?',   'Low',         'Hopeful',     NULL::smallint),
  ('energy',  4, 'How is your energy?',              'Drained',     'Energised',   NULL::smallint),
  ('support', 5, 'How supported do you feel?',       'Alone',       'Supported',   7::smallint)
) AS v(code, pos, prompt, lo, hi, thr);

WITH r AS (
  INSERT INTO giv.scoring_rule_sets (code, version, description, formula, window_checkins, min_checkins, scale_max, status)
  VALUES ('wellbeing', 1, 'Average of the five dials (0–10) over the last 7 check-ins, times 10.',
          '{"type":"mean_of_dimensions","dimensions":["rest","stress","outlook","energy","support"],"multiplier":10}'::jsonb,
          7, 1, 100, 'published') RETURNING id)
INSERT INTO giv.score_bands (rule_set_id, code, label, min_score)
SELECT r.id, v.code, v.label, v.min_score FROM r, (VALUES
  ('thriving', 'Thriving', 85), ('strong', 'Strong', 70), ('steady', 'Steady', 55),
  ('managing', 'Managing', 40), ('strained', 'Strained', 25), ('needs_support', 'Needs support', 0)
) AS v(code, label, min_score);

INSERT INTO giv.permissions (code, label, category) VALUES
  ('recipient_checkins.edit', 'Record check-ins about the person cared for', 'checkins');
INSERT INTO giv.role_default_permissions (role_code, permission_code) VALUES ('primary_caregiver', 'recipient_checkins.edit');

SELECT giv.attach_standard_triggers(t, a) FROM (VALUES
  ('schedule_item_participants', true), ('calendar_connections', true),
  ('external_calendars', false), ('calendar_sync_links', false), ('checkins', true),
  ('user_streaks', false), ('sam_conversations', true)
) AS x(t, a);
-- giv database · Version 1.0 · 21 Dec 2026
-- 004_sprint4.sql : Sprint 4 (1 – 14 Feb) – Sam answers grounded in the caregiver's data, Sam's daily summary. Additive only.

-- Which records Sam was given for an answer (ids only, no copy of the data), so an answer can be explained and audited.
CREATE TABLE giv.sam_message_sources (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  message_id    uuid NOT NULL REFERENCES giv.sam_messages(id),
  user_id       uuid NOT NULL REFERENCES giv.users(id),
  circle_id     uuid REFERENCES giv.care_circles(id),
  source_table  text NOT NULL,
  source_id     uuid,
  source_date   date,
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX sam_message_sources_message_idx ON giv.sam_message_sources (message_id);

-- One generated summary per user, circle and day ("3 things on Pop's plate today").
CREATE TABLE giv.sam_daily_summaries (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id          uuid NOT NULL REFERENCES giv.users(id),
  circle_id        uuid NOT NULL REFERENCES giv.care_circles(id),
  local_date       date NOT NULL,
  summary_text     text NOT NULL,
  flags            jsonb NOT NULL DEFAULT '[]'::jsonb,
  item_count       integer,
  inputs_hash      bytea,
  model_config_id  uuid REFERENCES giv.ai_model_configs(id),
  prompt_version_id uuid REFERENCES giv.sam_prompt_versions(id),
  generated_at     timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, circle_id, local_date)
);
-- giv database · Version 1.0 · 21 Dec 2026
-- 005_phase2.sql : Phase 2 – everything after the first release. Additive only: new tables, new nullable columns,
-- new indexes and new reference rows. No Phase 1 table is renamed, dropped or retyped.
-- Phase 2 will ship in several releases; this file can be split per release without changing its content.

-- ============================== Care recipient and clinician logins ==============================
-- No new table is needed: giv.circle_roles already holds 'care_recipient', 'clinician' and 'aide'.
INSERT INTO giv.role_default_permissions (role_code, permission_code) VALUES
  ('care_recipient', 'circle.view'), ('care_recipient', 'medications.view'), ('care_recipient', 'schedule.view'),
  ('care_recipient', 'messages.use'), ('care_recipient', 'contacts.view'),
  ('clinician', 'circle.view'), ('clinician', 'medications.view'), ('clinician', 'health.view'), ('clinician', 'messages.use'),
  ('aide', 'circle.view'), ('aide', 'schedule.view'), ('aide', 'medications.view'), ('aide', 'messages.use');

-- ============================== Medications: photo, label scan, pharmacy ==============================
CREATE TABLE giv.medication_label_scans (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id        uuid NOT NULL REFERENCES giv.care_circles(id),
  image_file_id    uuid NOT NULL REFERENCES giv.stored_files(id),
  status           text NOT NULL DEFAULT 'processing' CHECK (status IN ('processing','needs_review','confirmed','rejected','failed')),
  extracted_fields jsonb NOT NULL DEFAULT '{}'::jsonb,
  confidence       numeric,
  model_config_id  uuid REFERENCES giv.ai_model_configs(id),
  medication_id    uuid REFERENCES giv.medications(id),
  confirmed_by     uuid REFERENCES giv.users(id),
  confirmed_at     timestamptz,
  created_at       timestamptz NOT NULL DEFAULT now(),
  created_by       uuid REFERENCES giv.users(id)
);
CREATE INDEX medication_label_scans_circle_idx ON giv.medication_label_scans (circle_id, created_at DESC);

CREATE TABLE giv.pharmacy_links (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id           uuid NOT NULL REFERENCES giv.care_circles(id),
  contact_id          uuid REFERENCES giv.care_contacts(id),
  provider            text NOT NULL,
  external_patient_ref text,
  key_vault_secret_ref text,
  status              text NOT NULL DEFAULT 'connected' CHECK (status IN ('connected','needs_reauth','disconnected')),
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now(),
  created_by          uuid REFERENCES giv.users(id)
);
CREATE INDEX pharmacy_links_circle_idx ON giv.pharmacy_links (circle_id);

CREATE TABLE giv.refill_requests (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id        uuid NOT NULL REFERENCES giv.care_circles(id),
  medication_id    uuid NOT NULL REFERENCES giv.medications(id),
  pharmacy_link_id uuid REFERENCES giv.pharmacy_links(id),
  status           text NOT NULL DEFAULT 'requested' CHECK (status IN ('requested','accepted','ready','picked_up','rejected','cancelled')),
  external_ref     text,
  idempotency_key  text NOT NULL UNIQUE,
  requested_by     uuid REFERENCES giv.users(id),
  requested_at     timestamptz NOT NULL DEFAULT now(),
  ready_at         timestamptz,
  updated_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX refill_requests_med_idx ON giv.refill_requests (medication_id, requested_at DESC);

-- Notes about the day of the person cared for, entered by a caregiver (Summary card, recipient Highlights).
CREATE TABLE giv.recipient_daily_notes (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id         uuid NOT NULL REFERENCES giv.care_circles(id),
  care_recipient_id uuid NOT NULL REFERENCES giv.care_recipients(id),
  local_date        date NOT NULL,
  appetite          text,
  mood              text,
  sleep_quality     text,
  note              text,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  created_by        uuid NOT NULL REFERENCES giv.users(id),
  UNIQUE (circle_id, local_date, created_by)
);

-- ============================== Personal reminders ==============================
CREATE TABLE giv.reminders (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id          uuid NOT NULL REFERENCES giv.users(id),
  circle_id        uuid REFERENCES giv.care_circles(id),
  title            text NOT NULL,
  note             text,
  remind_at        timestamptz NOT NULL,
  time_zone        text NOT NULL,
  rrule            text,
  schedule_item_id uuid REFERENCES giv.schedule_items(id),
  source           text NOT NULL DEFAULT 'user' CHECK (source IN ('user','sam','highlight_chip','note')),
  status           text NOT NULL DEFAULT 'active' CHECK (status IN ('active','done','dismissed','snoozed')),
  snoozed_until    timestamptz,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  deleted_at       timestamptz
);
CREATE INDEX reminders_user_idx ON giv.reminders (user_id, remind_at) WHERE deleted_at IS NULL;
CREATE INDEX reminders_due_idx ON giv.reminders (remind_at) WHERE status = 'active' AND deleted_at IS NULL;

-- ============================== Messaging: attachments, voice notes, calls ==============================
CREATE TABLE giv.message_attachments (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  message_id    uuid NOT NULL REFERENCES giv.messages(id),
  thread_id     uuid NOT NULL REFERENCES giv.message_threads(id),
  file_id       uuid NOT NULL REFERENCES giv.stored_files(id),
  kind          text NOT NULL CHECK (kind IN ('image','document','voice_note')),
  duration_ms   integer,
  transcript    text,
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX message_attachments_message_idx ON giv.message_attachments (message_id);

CREATE TABLE giv.call_sessions (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  thread_id        uuid NOT NULL REFERENCES giv.message_threads(id),
  started_by       uuid NOT NULL REFERENCES giv.users(id),
  call_type        text NOT NULL CHECK (call_type IN ('voice','video')),
  provider         text NOT NULL DEFAULT 'azure_communication_services',
  provider_call_ref text,
  status           text NOT NULL DEFAULT 'ringing' CHECK (status IN ('ringing','active','ended','missed','declined','failed')),
  started_at       timestamptz NOT NULL DEFAULT now(),
  answered_at      timestamptz,
  ended_at         timestamptz
);
CREATE INDEX call_sessions_thread_idx ON giv.call_sessions (thread_id, started_at DESC);
-- Calls are not recorded: there is no column or table for call audio.

-- ============================== Sam: actions, memory, attachments, notes ==============================
-- A proposed action (create an appointment, pre-fill the Add Event form, add a reminder).
-- Nothing changes in the app until the caregiver confirms; result_table / result_id point to what was then created.
CREATE TABLE giv.sam_action_requests (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id          uuid NOT NULL REFERENCES giv.users(id),
  circle_id        uuid REFERENCES giv.care_circles(id),
  conversation_id  uuid REFERENCES giv.sam_conversations(id),
  message_id       uuid REFERENCES giv.sam_messages(id),
  tool_name        text NOT NULL,
  arguments        jsonb NOT NULL DEFAULT '{}'::jsonb,
  status           text NOT NULL DEFAULT 'proposed' CHECK (status IN ('proposed','confirmed','rejected','executed','failed','expired')),
  requires_confirmation boolean NOT NULL DEFAULT true,
  confirmed_at     timestamptz,
  executed_at      timestamptz,
  result_table     text,
  result_id        uuid,
  error_detail     text,
  idempotency_key  text NOT NULL UNIQUE,
  created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX sam_action_requests_user_idx ON giv.sam_action_requests (user_id, created_at DESC);

-- Long-term memory. Written only while the user's 'sam_memory' consent is granted; the user can list and delete items.
-- The vector dimension is fixed per embedding model; a new model gets a new nullable column or table (additive).
CREATE TABLE giv.sam_memory_items (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id            uuid NOT NULL REFERENCES giv.users(id),
  circle_id          uuid REFERENCES giv.care_circles(id),
  kind               text NOT NULL CHECK (kind IN ('fact','preference','summary','note')),
  content            text NOT NULL,
  embedding          vector(1536),
  embedding_model_id uuid REFERENCES giv.ai_model_configs(id),
  source_table       text,
  source_id          uuid,
  consent_record_id  uuid NOT NULL REFERENCES giv.consent_records(id),
  importance         smallint NOT NULL DEFAULT 0,
  last_used_at       timestamptz,
  expires_at         timestamptz,
  created_at         timestamptz NOT NULL DEFAULT now(),
  deleted_at         timestamptz
);
CREATE INDEX sam_memory_items_user_idx ON giv.sam_memory_items (user_id) WHERE deleted_at IS NULL;
CREATE INDEX sam_memory_items_embedding_idx ON giv.sam_memory_items USING hnsw (embedding vector_cosine_ops);

CREATE TABLE giv.sam_message_attachments (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  message_id  uuid NOT NULL REFERENCES giv.sam_messages(id),
  user_id     uuid NOT NULL REFERENCES giv.users(id),
  file_id     uuid NOT NULL REFERENCES giv.stored_files(id),
  kind        text NOT NULL CHECK (kind IN ('image','document')),
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX sam_message_attachments_message_idx ON giv.sam_message_attachments (message_id);

-- Notes the caregiver chooses to give Sam ("Tell Sam" on Highlights). Only submitted notes are stored.
CREATE TABLE giv.sam_notes (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      uuid NOT NULL REFERENCES giv.users(id),
  circle_id    uuid REFERENCES giv.care_circles(id),
  local_date   date NOT NULL,
  content      text NOT NULL,
  origin       text NOT NULL DEFAULT 'highlights' CHECK (origin IN ('highlights','checkin','chat')),
  processed_at timestamptz,
  created_at   timestamptz NOT NULL DEFAULT now(),
  deleted_at   timestamptz
);
CREATE INDEX sam_notes_user_idx ON giv.sam_notes (user_id, local_date DESC);

-- Voice: speech is turned into text on request and only the text the user sends is kept (sam_messages.input_mode).
-- There is no table for audio captured in the background and none for text the user deleted before sending.

-- ============================== Self-care: Journal ==============================
CREATE TABLE giv.mood_tags (
  code        text PRIMARY KEY,
  label       text NOT NULL,
  sort_order  smallint NOT NULL DEFAULT 0,
  is_active   boolean NOT NULL DEFAULT true
);
CREATE TABLE giv.journal_prompts (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  category    text NOT NULL,
  prompt_text text NOT NULL,
  locale      text NOT NULL DEFAULT 'en-US',
  is_active   boolean NOT NULL DEFAULT true,
  sort_order  integer NOT NULL DEFAULT 0,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);
-- Private to the author by design: no circle_id column exists, so an entry cannot be shared with a Care Circle.
-- The text is encrypted by the API before it reaches the database (envelope encryption; the key stays in Key Vault).
-- shared_with_sam is false unless the author turns it on for that entry and holds the 'journal_shared_with_sam' consent.
CREATE TABLE giv.journal_entries (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  author_user_id   uuid NOT NULL REFERENCES giv.users(id),
  local_date       date NOT NULL,
  title_ciphertext bytea,
  body_ciphertext  bytea NOT NULL,
  key_vault_key_ref text NOT NULL,
  encryption_version smallint NOT NULL DEFAULT 1,
  prompt_id        uuid REFERENCES giv.journal_prompts(id),
  mood_code        text REFERENCES giv.mood_tags(code),
  shared_with_sam  boolean NOT NULL DEFAULT false,
  word_count       integer,
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now(),
  deleted_at       timestamptz
);
CREATE INDEX journal_entries_author_idx ON giv.journal_entries (author_user_id, local_date DESC) WHERE deleted_at IS NULL;

-- ============================== Self-care: Me Time ==============================
CREATE TABLE giv.content_partners (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name         text NOT NULL UNIQUE,
  kind         text NOT NULL CHECK (kind IN ('publisher','activity_partner')),
  website_url  text,
  logo_file_id uuid REFERENCES giv.stored_files(id),
  licence_note text,
  is_active    boolean NOT NULL DEFAULT true,
  created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE giv.me_time_activities (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code          text NOT NULL UNIQUE,
  category      text NOT NULL CHECK (category IN ('reset','recharge','lift')),
  title         text NOT NULL,
  description   text,
  instructions  text,
  duration_minutes smallint NOT NULL,
  partner_id    uuid REFERENCES giv.content_partners(id),
  external_url  text,
  media_file_id uuid REFERENCES giv.stored_files(id),
  is_active     boolean NOT NULL DEFAULT true,
  sort_order    integer NOT NULL DEFAULT 0,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE giv.me_time_sessions (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid NOT NULL REFERENCES giv.users(id),
  activity_id    uuid NOT NULL REFERENCES giv.me_time_activities(id),
  local_date     date NOT NULL,
  week_start_date date NOT NULL,
  planned_seconds integer,
  elapsed_seconds integer,
  status         text NOT NULL DEFAULT 'started' CHECK (status IN ('started','completed','abandoned')),
  started_at     timestamptz NOT NULL DEFAULT now(),
  completed_at   timestamptz
);
CREATE INDEX me_time_sessions_user_week_idx ON giv.me_time_sessions (user_id, week_start_date) WHERE status = 'completed';

-- ============================== Self-care: Explore ==============================
CREATE TABLE giv.article_topics (
  code        text PRIMARY KEY,
  label       text NOT NULL,
  is_caregiving boolean NOT NULL DEFAULT true,
  sort_order  smallint NOT NULL DEFAULT 0
);
-- Default assumption: giv links out to the publisher's own page, so only the title, a short summary and the URL are stored.
CREATE TABLE giv.articles (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  partner_id    uuid REFERENCES giv.content_partners(id),
  topic_code    text REFERENCES giv.article_topics(code),
  title         text NOT NULL,
  summary       text,
  source_url    text NOT NULL,
  image_file_id uuid REFERENCES giv.stored_files(id),
  read_minutes  smallint,
  is_featured   boolean NOT NULL DEFAULT false,
  status        text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','published','archived')),
  published_at  timestamptz,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX articles_feed_idx ON giv.articles (topic_code, published_at DESC) WHERE status = 'published';
CREATE TABLE giv.article_bookmarks (
  user_id     uuid NOT NULL REFERENCES giv.users(id),
  article_id  uuid NOT NULL REFERENCES giv.articles(id),
  saved_at    timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, article_id)
);
-- Tailoring: links any piece of content to the conditions it suits.
CREATE TABLE giv.content_condition_tags (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  content_table text NOT NULL CHECK (content_table IN ('articles','me_time_activities','journal_prompts','notification_templates','community_spaces')),
  content_id    uuid NOT NULL,
  condition_id  uuid NOT NULL REFERENCES giv.conditions(id),
  UNIQUE (content_table, content_id, condition_id)
);
CREATE INDEX content_condition_tags_condition_idx ON giv.content_condition_tags (condition_id, content_table);

-- ============================== Self-care: Community ==============================
CREATE TABLE giv.community_spaces (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code        text NOT NULL UNIQUE,
  name        text NOT NULL,
  description text,
  guidelines  text,
  is_active   boolean NOT NULL DEFAULT true,
  sort_order  integer NOT NULL DEFAULT 0,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE giv.community_memberships (
  space_id     uuid NOT NULL REFERENCES giv.community_spaces(id),
  user_id      uuid NOT NULL REFERENCES giv.users(id),
  display_alias text,
  joined_at    timestamptz NOT NULL DEFAULT now(),
  left_at      timestamptz,
  muted_until  timestamptz,
  PRIMARY KEY (space_id, user_id)
);
CREATE TABLE giv.community_posts (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  space_id       uuid NOT NULL REFERENCES giv.community_spaces(id),
  author_user_id uuid NOT NULL REFERENCES giv.users(id),
  post_type      text NOT NULL DEFAULT 'question' CHECK (post_type IN ('question','win','tip','other')),
  is_anonymous   boolean NOT NULL DEFAULT false,
  body           text NOT NULL,
  status         text NOT NULL DEFAULT 'visible' CHECK (status IN ('visible','pending_review','hidden','removed')),
  comment_count  integer NOT NULL DEFAULT 0,
  reaction_count integer NOT NULL DEFAULT 0,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  deleted_at     timestamptz
);
CREATE INDEX community_posts_space_idx ON giv.community_posts (space_id, created_at DESC) WHERE status = 'visible';
CREATE TABLE giv.community_comments (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id        uuid NOT NULL REFERENCES giv.community_posts(id),
  author_user_id uuid NOT NULL REFERENCES giv.users(id),
  is_anonymous   boolean NOT NULL DEFAULT false,
  body           text NOT NULL,
  status         text NOT NULL DEFAULT 'visible' CHECK (status IN ('visible','pending_review','hidden','removed')),
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  deleted_at     timestamptz
);
CREATE INDEX community_comments_post_idx ON giv.community_comments (post_id, created_at);
CREATE TABLE giv.community_reactions (
  post_id     uuid NOT NULL REFERENCES giv.community_posts(id),
  user_id     uuid NOT NULL REFERENCES giv.users(id),
  reaction    text NOT NULL DEFAULT 'support',
  created_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (post_id, user_id)
);
CREATE TABLE giv.community_reports (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reporter_user_id uuid NOT NULL REFERENCES giv.users(id),
  post_id          uuid REFERENCES giv.community_posts(id),
  comment_id       uuid REFERENCES giv.community_comments(id),
  reason           text NOT NULL,
  detail           text,
  status           text NOT NULL DEFAULT 'open' CHECK (status IN ('open','reviewing','actioned','dismissed')),
  created_at       timestamptz NOT NULL DEFAULT now(),
  resolved_at      timestamptz,
  CHECK ((post_id IS NOT NULL) <> (comment_id IS NOT NULL))
);
CREATE INDEX community_reports_open_idx ON giv.community_reports (created_at) WHERE status IN ('open','reviewing');
CREATE TABLE giv.community_blocks (
  user_id          uuid NOT NULL REFERENCES giv.users(id),
  blocked_user_id  uuid NOT NULL REFERENCES giv.users(id),
  created_at       timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, blocked_user_id)
);

-- Read models for the app. They hide the author of anonymous posts and drop posts from people the reader blocked.
CREATE VIEW giv.community_feed WITH (security_barrier = true) AS
  SELECT p.id, p.space_id,
         CASE WHEN p.is_anonymous THEN NULL ELSE p.author_user_id END AS author_user_id,
         (p.author_user_id = giv.current_user_id()) AS is_mine,
         p.post_type, p.is_anonymous, p.body, p.comment_count, p.reaction_count, p.created_at
  FROM giv.community_posts p
  WHERE p.status = 'visible' AND p.deleted_at IS NULL AND giv.current_user_id() IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM giv.community_blocks b
                     WHERE b.user_id = giv.current_user_id() AND b.blocked_user_id = p.author_user_id);
CREATE VIEW giv.community_comment_feed WITH (security_barrier = true) AS
  SELECT c.id, c.post_id,
         CASE WHEN c.is_anonymous THEN NULL ELSE c.author_user_id END AS author_user_id,
         (c.author_user_id = giv.current_user_id()) AS is_mine,
         c.is_anonymous, c.body, c.created_at
  FROM giv.community_comments c
  WHERE c.status = 'visible' AND c.deleted_at IS NULL AND giv.current_user_id() IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM giv.community_blocks b
                     WHERE b.user_id = giv.current_user_id() AND b.blocked_user_id = c.author_user_id);

-- ============================== Highlights and nudges ==============================
CREATE TABLE giv.highlights (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id           uuid NOT NULL REFERENCES giv.users(id),
  subject           text NOT NULL CHECK (subject IN ('caregiver','care_recipient')),
  circle_id         uuid REFERENCES giv.care_circles(id),
  care_recipient_id uuid REFERENCES giv.care_recipients(id),
  for_local_date    date NOT NULL,
  headline          text,
  body              jsonb NOT NULL DEFAULT '[]'::jsonb,
  model_config_id   uuid REFERENCES giv.ai_model_configs(id),
  prompt_version_id uuid REFERENCES giv.sam_prompt_versions(id),
  generated_at      timestamptz NOT NULL DEFAULT now(),
  viewed_at         timestamptz,
  CHECK (subject = 'caregiver' OR circle_id IS NOT NULL)
);
CREATE UNIQUE INDEX highlights_caregiver_uq ON giv.highlights (user_id, for_local_date) WHERE subject = 'caregiver';
CREATE UNIQUE INDEX highlights_recipient_uq ON giv.highlights (user_id, circle_id, for_local_date) WHERE subject = 'care_recipient';
-- Links back to the records a highlight was built from (ids only).
CREATE TABLE giv.highlight_sources (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  highlight_id  uuid NOT NULL REFERENCES giv.highlights(id),
  user_id       uuid NOT NULL REFERENCES giv.users(id),
  source_table  text NOT NULL,
  source_id     uuid NOT NULL
);
CREATE INDEX highlight_sources_highlight_idx ON giv.highlight_sources (highlight_id);
-- Suggestion chips, self-care nudges on Home and Sam's suggested reminders share one table.
CREATE TABLE giv.suggestions (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id          uuid NOT NULL REFERENCES giv.users(id),
  circle_id        uuid REFERENCES giv.care_circles(id),
  highlight_id     uuid REFERENCES giv.highlights(id),
  surface          text NOT NULL CHECK (surface IN ('highlights','home','my_day')),
  suggestion_type  text NOT NULL CHECK (suggestion_type IN ('refill_pickup','block_time','reminder','schedule_item','me_time','article','checkin','other')),
  label            text NOT NULL,
  payload          jsonb NOT NULL DEFAULT '{}'::jsonb,
  origin           text NOT NULL DEFAULT 'rules' CHECK (origin IN ('rules','sam','sam_note')),
  source_table     text,
  source_id        uuid,
  status           text NOT NULL DEFAULT 'shown' CHECK (status IN ('shown','accepted','dismissed','expired')),
  result_table     text,
  result_id        uuid,
  show_from        timestamptz NOT NULL DEFAULT now(),
  expires_at       timestamptz,
  acted_at         timestamptz,
  created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX suggestions_user_idx ON giv.suggestions (user_id, surface, show_from DESC) WHERE status = 'shown';

-- ============================== Health & devices ==============================
CREATE TABLE giv.metric_definitions (
  code          text PRIMARY KEY,
  label         text NOT NULL,
  category      text NOT NULL CHECK (category IN ('heart','sleep','activity','vitals','body')),
  unit          text NOT NULL,
  value_kind    text NOT NULL DEFAULT 'instant' CHECK (value_kind IN ('instant','interval','daily_total')),
  normal_low    numeric,
  normal_high   numeric,
  coding_system text,
  coding_code   text,
  sort_order    smallint NOT NULL DEFAULT 0,
  is_active     boolean NOT NULL DEFAULT true
);
CREATE TABLE giv.device_providers (
  code        text PRIMARY KEY,
  label       text NOT NULL,
  kind        text NOT NULL CHECK (kind IN ('wearable','phone_health','home_medical')),
  auth_type   text NOT NULL CHECK (auth_type IN ('oauth2','on_device','bluetooth','vendor_cloud')),
  is_active   boolean NOT NULL DEFAULT false
);
-- OAuth tokens are never stored here: key_vault_secret_ref names the Key Vault secret that holds them.
CREATE TABLE giv.device_connections (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id           uuid NOT NULL REFERENCES giv.care_circles(id),
  care_recipient_id   uuid NOT NULL REFERENCES giv.care_recipients(id),
  provider_code       text NOT NULL REFERENCES giv.device_providers(code),
  device_label        text,
  external_user_ref   text,
  key_vault_secret_ref text,
  scopes              text[],
  status              text NOT NULL DEFAULT 'connected' CHECK (status IN ('connected','needs_reauth','disconnected','error')),
  sync_cursor         text,
  last_synced_at      timestamptz,
  last_error          text,
  consent_record_id   uuid REFERENCES giv.consent_records(id),
  connected_by        uuid REFERENCES giv.users(id),
  connected_at        timestamptz NOT NULL DEFAULT now(),
  disconnected_at     timestamptz,
  updated_at          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX device_connections_circle_idx ON giv.device_connections (circle_id);

-- Time-series readings, range-partitioned by month on measured_at. Old months are detached or dropped by policy.
CREATE TABLE giv.health_readings (
  id                 uuid NOT NULL DEFAULT gen_random_uuid(),
  circle_id          uuid NOT NULL,
  care_recipient_id  uuid NOT NULL,
  metric_code        text NOT NULL,
  measured_at        timestamptz NOT NULL,
  period_end_at      timestamptz,
  value_numeric      numeric,
  value_secondary    numeric,
  value_json         jsonb,
  unit               text NOT NULL,
  connection_id      uuid,
  source             text NOT NULL DEFAULT 'device' CHECK (source IN ('device','manual','import')),
  external_id        text,
  entered_by         uuid,
  received_at        timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (id, measured_at)
) PARTITION BY RANGE (measured_at);
CREATE TABLE giv.health_readings_default PARTITION OF giv.health_readings DEFAULT;
CREATE INDEX health_readings_lookup_idx ON giv.health_readings (care_recipient_id, metric_code, measured_at DESC);
CREATE INDEX health_readings_circle_idx ON giv.health_readings (circle_id, measured_at DESC);
-- Re-delivered readings from a device are ignored (idempotent ingestion).
CREATE UNIQUE INDEX health_readings_external_uq ON giv.health_readings (connection_id, metric_code, external_id, measured_at) WHERE external_id IS NOT NULL;

CREATE TABLE giv.health_daily_summaries (
  care_recipient_id uuid NOT NULL REFERENCES giv.care_recipients(id),
  circle_id         uuid NOT NULL REFERENCES giv.care_circles(id),
  metric_code       text NOT NULL REFERENCES giv.metric_definitions(code),
  local_date        date NOT NULL,
  min_value         numeric,
  max_value         numeric,
  avg_value         numeric,
  total_value       numeric,
  reading_count     integer NOT NULL DEFAULT 0,
  detail            jsonb,
  computed_at       timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (care_recipient_id, metric_code, local_date)
);
CREATE TABLE giv.clinician_shares (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  circle_id         uuid NOT NULL REFERENCES giv.care_circles(id),
  care_recipient_id uuid NOT NULL REFERENCES giv.care_recipients(id),
  clinician_user_id uuid REFERENCES giv.users(id),
  clinician_contact_id uuid REFERENCES giv.care_contacts(id),
  metric_codes      text[] NOT NULL DEFAULT '{}',
  delivery          text NOT NULL DEFAULT 'in_app' CHECK (delivery IN ('in_app','email_report','integration')),
  consent_record_id uuid NOT NULL REFERENCES giv.consent_records(id),
  status            text NOT NULL DEFAULT 'active' CHECK (status IN ('active','paused','revoked')),
  granted_by        uuid NOT NULL REFERENCES giv.users(id),
  granted_at        timestamptz NOT NULL DEFAULT now(),
  revoked_at        timestamptz,
  CHECK (clinician_user_id IS NOT NULL OR clinician_contact_id IS NOT NULL)
);
CREATE INDEX clinician_shares_circle_idx ON giv.clinician_shares (circle_id) WHERE status = 'active';

-- ============================== Admin, support and content tools ==============================
CREATE TABLE giv.staff_users (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       uuid REFERENCES giv.users(id),
  email         citext NOT NULL UNIQUE,
  display_name  text NOT NULL,
  organisation  text NOT NULL,
  entra_object_id text UNIQUE,
  role          text NOT NULL CHECK (role IN ('support','content_editor','moderator','admin')),
  is_active     boolean NOT NULL DEFAULT true,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE giv.support_tickets (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       uuid REFERENCES giv.users(id),
  subject       text NOT NULL,
  description   text,
  category      text,
  status        text NOT NULL DEFAULT 'open' CHECK (status IN ('open','in_progress','waiting_on_user','resolved','closed')),
  priority      text NOT NULL DEFAULT 'normal' CHECK (priority IN ('low','normal','high','urgent')),
  assigned_staff_id uuid REFERENCES giv.staff_users(id),
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  resolved_at   timestamptz
);
CREATE INDEX support_tickets_open_idx ON giv.support_tickets (status, created_at);
CREATE TABLE giv.support_ticket_events (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  ticket_id   uuid NOT NULL REFERENCES giv.support_tickets(id),
  staff_id    uuid REFERENCES giv.staff_users(id),
  user_id     uuid REFERENCES giv.users(id),
  event_type  text NOT NULL CHECK (event_type IN ('note','reply','status_change','assignment','record_access')),
  body        text,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX support_ticket_events_ticket_idx ON giv.support_ticket_events (ticket_id, created_at);
-- Every edit staff make to content (prompts, activities, articles, templates): who, when, before and after.
CREATE TABLE giv.content_revisions (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  content_table text NOT NULL,
  content_id    uuid NOT NULL,
  revision      integer NOT NULL,
  snapshot      jsonb NOT NULL,
  change_note   text,
  staff_id      uuid REFERENCES giv.staff_users(id),
  created_at    timestamptz NOT NULL DEFAULT now(),
  UNIQUE (content_table, content_id, revision)
);
CREATE TABLE giv.moderation_actions (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  report_id     uuid REFERENCES giv.community_reports(id),
  post_id       uuid REFERENCES giv.community_posts(id),
  comment_id    uuid REFERENCES giv.community_comments(id),
  target_user_id uuid REFERENCES giv.users(id),
  action        text NOT NULL CHECK (action IN ('hide','remove','restore','warn_user','suspend_user','dismiss_report')),
  reason        text,
  staff_id      uuid REFERENCES giv.staff_users(id),
  automated     boolean NOT NULL DEFAULT false,
  created_at    timestamptz NOT NULL DEFAULT now()
);

-- ============================== Billing & subscriptions ==============================
CREATE TABLE giv.subscription_plans (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code          text NOT NULL UNIQUE,
  name          text NOT NULL,
  billing_period text NOT NULL CHECK (billing_period IN ('none','monthly','yearly')),
  store_product_id_apple  text,
  store_product_id_google text,
  entitlements  jsonb NOT NULL DEFAULT '{}'::jsonb,
  is_active     boolean NOT NULL DEFAULT true,
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE giv.subscriptions (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         uuid NOT NULL REFERENCES giv.users(id),
  plan_id         uuid NOT NULL REFERENCES giv.subscription_plans(id),
  provider        text NOT NULL CHECK (provider IN ('app_store','google_play','sponsor','manual')),
  provider_subscription_ref text,
  sponsor_name    text,
  status          text NOT NULL CHECK (status IN ('trialing','active','in_grace','paused','cancelled','expired')),
  current_period_start timestamptz,
  current_period_end   timestamptz,
  auto_renews     boolean NOT NULL DEFAULT true,
  cancelled_at    timestamptz,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX subscriptions_user_idx ON giv.subscriptions (user_id);
CREATE UNIQUE INDEX subscriptions_provider_ref_uq ON giv.subscriptions (provider, provider_subscription_ref) WHERE provider_subscription_ref IS NOT NULL;
-- Store notifications (App Store Server Notifications, Play RTDN). No card data is ever stored.
CREATE TABLE giv.subscription_events (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  subscription_id  uuid REFERENCES giv.subscriptions(id),
  user_id          uuid REFERENCES giv.users(id),
  provider         text NOT NULL,
  provider_event_id text NOT NULL,
  event_type       text NOT NULL,
  payload          jsonb NOT NULL DEFAULT '{}'::jsonb,
  received_at      timestamptz NOT NULL DEFAULT now(),
  processed_at     timestamptz,
  UNIQUE (provider, provider_event_id)
);

-- ============================== Reference data ==============================
INSERT INTO giv.permissions (code, label, category) VALUES
  ('health.manage_devices', 'Connect and disconnect devices', 'health'),
  ('health.share',          'Share readings with a clinician', 'health'),
  ('recipient_notes.edit',  'Add daily notes about the person cared for', 'checkins');
INSERT INTO giv.role_default_permissions (role_code, permission_code) VALUES
  ('primary_caregiver', 'health.manage_devices'), ('primary_caregiver', 'health.share'), ('primary_caregiver', 'recipient_notes.edit');

INSERT INTO giv.device_providers (code, label, kind, auth_type) VALUES
  ('oura',         'Oura Ring',         'wearable',     'oauth2'),
  ('apple_health', 'Apple Health',      'phone_health', 'on_device'),
  ('whoop',        'Whoop',             'wearable',     'oauth2'),
  ('fitbit',       'Fitbit',            'wearable',     'oauth2'),
  ('bp_cuff',      'Blood pressure cuff','home_medical','vendor_cloud'),
  ('glucose_monitor','Glucose monitor', 'home_medical', 'vendor_cloud'),
  ('pulse_oximeter','Pulse oximeter',   'home_medical', 'vendor_cloud'),
  ('smart_scale',  'Smart scale',       'home_medical', 'vendor_cloud');

INSERT INTO giv.metric_definitions (code, label, category, unit, value_kind, sort_order) VALUES
  ('resting_heart_rate', 'Resting heart rate', 'heart', 'bpm', 'instant', 1),
  ('heart_rate',         'Heart rate',         'heart', 'bpm', 'instant', 2),
  ('hrv',                'Heart-rate variability', 'heart', 'ms', 'instant', 3),
  ('sleep_total',        'Total sleep',        'sleep', 'min', 'interval', 4),
  ('sleep_deep',         'Deep sleep',         'sleep', 'min', 'interval', 5),
  ('sleep_rem',          'REM sleep',          'sleep', 'min', 'interval', 6),
  ('sleep_light',        'Light sleep',        'sleep', 'min', 'interval', 7),
  ('steps',              'Steps',              'activity', 'count', 'daily_total', 8),
  ('active_minutes',     'Active minutes',     'activity', 'min', 'daily_total', 9),
  ('blood_pressure',     'Blood pressure (systolic / diastolic)', 'vitals', 'mmHg', 'instant', 10),
  ('blood_glucose',      'Blood glucose',      'vitals', 'mg/dL', 'instant', 11),
  ('spo2',               'Blood oxygen',       'vitals', '%', 'instant', 12),
  ('body_temperature',   'Body temperature',   'vitals', 'degF', 'instant', 13),
  ('weight',             'Weight',             'body', 'lb', 'instant', 14);

SELECT giv.attach_standard_triggers(t, a) FROM (VALUES
  ('medication_label_scans', true), ('pharmacy_links', true), ('refill_requests', true), ('recipient_daily_notes', true),
  ('reminders', false), ('journal_entries', true), ('journal_prompts', false), ('me_time_activities', false),
  ('articles', false), ('community_posts', false), ('community_comments', false), ('device_connections', true),
  ('clinician_shares', true), ('staff_users', false), ('support_tickets', false), ('subscriptions', false),
  ('sam_memory_items', false), ('sam_action_requests', true)
) AS x(t, a);
-- giv database · Version 1.0 · 21 Dec 2026
-- rls_policies.sql : row-level security and table privileges for every table.
-- Safe to run again after each sprint migration: tables that do not exist yet are skipped, policies are re-created.
-- Model: the API connects as giv_app and runs  SET LOCAL app.user_id = '<users.id>'  at the start of each transaction.
--        With no app.user_id set, giv_app sees nothing. Workers connect as giv_service.
--        FORCE is set on every table holding PHI, personal or private data, so even the owner role is bound by policy;
--        the owner keeps read-only policies on the few tables the access helper functions look up.
--        journal_entries is the one table the service role cannot read freely (author only; see below).

-- users (Sprint 1): A user sees their own row and the basic profile of people who share a Care Circle with them; only the user changes their own row. Rows are created by the sign-in service.
DO $rls$ BEGIN
  IF to_regclass('giv.users') IS NOT NULL THEN
    ALTER TABLE giv.users ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.users FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS users_p1 ON giv.users;
    CREATE POLICY users_p1 ON giv.users FOR SELECT TO giv_app USING (id = giv.current_user_id() OR giv.shares_circle_with(id));
    DROP POLICY IF EXISTS users_p2 ON giv.users;
    CREATE POLICY users_p2 ON giv.users FOR UPDATE TO giv_app USING (id = giv.current_user_id()) WITH CHECK (id = giv.current_user_id());
    DROP POLICY IF EXISTS users_p3 ON giv.users;
    CREATE POLICY users_p3 ON giv.users FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.users FROM giv_app, giv_service;
    GRANT SELECT, UPDATE ON giv.users TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.users TO giv_service;
  END IF;
END $rls$;

-- user_identities (Sprint 1): Only the user it belongs to (user_id = signed-in user); read-only for the app, written by the service.
DO $rls$ BEGIN
  IF to_regclass('giv.user_identities') IS NOT NULL THEN
    ALTER TABLE giv.user_identities ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.user_identities FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS user_identities_p1 ON giv.user_identities;
    CREATE POLICY user_identities_p1 ON giv.user_identities FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS user_identities_p2 ON giv.user_identities;
    CREATE POLICY user_identities_p2 ON giv.user_identities FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.user_identities FROM giv_app, giv_service;
    GRANT SELECT ON giv.user_identities TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.user_identities TO giv_service;
  END IF;
END $rls$;

-- user_devices (Sprint 1): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.user_devices') IS NOT NULL THEN
    ALTER TABLE giv.user_devices ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.user_devices FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS user_devices_p1 ON giv.user_devices;
    CREATE POLICY user_devices_p1 ON giv.user_devices FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS user_devices_p2 ON giv.user_devices;
    CREATE POLICY user_devices_p2 ON giv.user_devices FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.user_devices FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.user_devices TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.user_devices TO giv_service;
  END IF;
END $rls$;

-- account_deletion_requests (Sprint 1): A user sees and creates only their own requests; the deletion job runs as the service.
DO $rls$ BEGIN
  IF to_regclass('giv.account_deletion_requests') IS NOT NULL THEN
    ALTER TABLE giv.account_deletion_requests ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.account_deletion_requests FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS account_deletion_requests_p1 ON giv.account_deletion_requests;
    CREATE POLICY account_deletion_requests_p1 ON giv.account_deletion_requests FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS account_deletion_requests_p2 ON giv.account_deletion_requests;
    CREATE POLICY account_deletion_requests_p2 ON giv.account_deletion_requests FOR INSERT TO giv_app WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS account_deletion_requests_p3 ON giv.account_deletion_requests;
    CREATE POLICY account_deletion_requests_p3 ON giv.account_deletion_requests FOR UPDATE TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS account_deletion_requests_p4 ON giv.account_deletion_requests;
    CREATE POLICY account_deletion_requests_p4 ON giv.account_deletion_requests FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.account_deletion_requests FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.account_deletion_requests TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.account_deletion_requests TO giv_service;
  END IF;
END $rls$;

-- stored_files (Sprint 1): The uploader, and members of the Care Circle the file belongs to, can see it; only the uploader changes it.
DO $rls$ BEGIN
  IF to_regclass('giv.stored_files') IS NOT NULL THEN
    ALTER TABLE giv.stored_files ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.stored_files FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS stored_files_p1 ON giv.stored_files;
    CREATE POLICY stored_files_p1 ON giv.stored_files FOR SELECT TO giv_app USING (owner_user_id = giv.current_user_id() OR (circle_id IS NOT NULL AND giv.is_circle_member(circle_id)));
    DROP POLICY IF EXISTS stored_files_p2 ON giv.stored_files;
    CREATE POLICY stored_files_p2 ON giv.stored_files FOR INSERT TO giv_app WITH CHECK (owner_user_id = giv.current_user_id() AND (circle_id IS NULL OR giv.is_circle_member(circle_id)));
    DROP POLICY IF EXISTS stored_files_p3 ON giv.stored_files;
    CREATE POLICY stored_files_p3 ON giv.stored_files FOR UPDATE TO giv_app USING (owner_user_id = giv.current_user_id()) WITH CHECK (owner_user_id = giv.current_user_id());
    DROP POLICY IF EXISTS stored_files_p4 ON giv.stored_files;
    CREATE POLICY stored_files_p4 ON giv.stored_files FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.stored_files FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.stored_files TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.stored_files TO giv_service;
  END IF;
END $rls$;

-- care_recipients (Sprint 1): Visible to members of that person's Care Circle (and to the person, once they log in). Edited by members with "edit profile".
DO $rls$ BEGIN
  IF to_regclass('giv.care_recipients') IS NOT NULL THEN
    ALTER TABLE giv.care_recipients ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.care_recipients FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS care_recipients_p1 ON giv.care_recipients;
    CREATE POLICY care_recipients_p1 ON giv.care_recipients FOR SELECT TO giv_app USING (giv.can_see_recipient(id));
    DROP POLICY IF EXISTS care_recipients_p2 ON giv.care_recipients;
    CREATE POLICY care_recipients_p2 ON giv.care_recipients FOR INSERT TO giv_app WITH CHECK (created_by = giv.current_user_id());
    DROP POLICY IF EXISTS care_recipients_p3 ON giv.care_recipients;
    CREATE POLICY care_recipients_p3 ON giv.care_recipients FOR UPDATE TO giv_app USING (created_by = giv.current_user_id() OR EXISTS (SELECT 1 FROM giv.care_circles c WHERE c.care_recipient_id = care_recipients.id AND giv.has_circle_permission(c.id, 'circle.edit_profile'))) WITH CHECK (true);
    DROP POLICY IF EXISTS care_recipients_p4 ON giv.care_recipients;
    CREATE POLICY care_recipients_p4 ON giv.care_recipients FOR SELECT TO giv_migrator USING (true);
    DROP POLICY IF EXISTS care_recipients_p5 ON giv.care_recipients;
    CREATE POLICY care_recipients_p5 ON giv.care_recipients FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.care_recipients FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.care_recipients TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.care_recipients TO giv_service;
  END IF;
END $rls$;

-- care_circles (Sprint 1): Visible to its members; created by the first caregiver; changed by members with "edit profile".
DO $rls$ BEGIN
  IF to_regclass('giv.care_circles') IS NOT NULL THEN
    ALTER TABLE giv.care_circles ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.care_circles FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS care_circles_p1 ON giv.care_circles;
    CREATE POLICY care_circles_p1 ON giv.care_circles FOR SELECT TO giv_app USING (giv.is_circle_member(id) OR created_by = giv.current_user_id());
    DROP POLICY IF EXISTS care_circles_p2 ON giv.care_circles;
    CREATE POLICY care_circles_p2 ON giv.care_circles FOR INSERT TO giv_app WITH CHECK (created_by = giv.current_user_id());
    DROP POLICY IF EXISTS care_circles_p3 ON giv.care_circles;
    CREATE POLICY care_circles_p3 ON giv.care_circles FOR UPDATE TO giv_app USING (giv.has_circle_permission(id, 'circle.edit_profile')) WITH CHECK (giv.has_circle_permission(id, 'circle.edit_profile'));
    DROP POLICY IF EXISTS care_circles_p4 ON giv.care_circles;
    CREATE POLICY care_circles_p4 ON giv.care_circles FOR SELECT TO giv_migrator USING (true);
    DROP POLICY IF EXISTS care_circles_p5 ON giv.care_circles;
    CREATE POLICY care_circles_p5 ON giv.care_circles FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.care_circles FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.care_circles TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.care_circles TO giv_service;
  END IF;
END $rls$;

-- circle_roles (Sprint 1): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.circle_roles') IS NOT NULL THEN
    ALTER TABLE giv.circle_roles ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS circle_roles_p1 ON giv.circle_roles;
    CREATE POLICY circle_roles_p1 ON giv.circle_roles FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS circle_roles_p2 ON giv.circle_roles;
    CREATE POLICY circle_roles_p2 ON giv.circle_roles FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.circle_roles FROM giv_app, giv_service;
    GRANT SELECT ON giv.circle_roles TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.circle_roles TO giv_service;
  END IF;
END $rls$;

-- permissions (Sprint 1): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.permissions') IS NOT NULL THEN
    ALTER TABLE giv.permissions ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS permissions_p1 ON giv.permissions;
    CREATE POLICY permissions_p1 ON giv.permissions FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS permissions_p2 ON giv.permissions;
    CREATE POLICY permissions_p2 ON giv.permissions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.permissions FROM giv_app, giv_service;
    GRANT SELECT ON giv.permissions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.permissions TO giv_service;
  END IF;
END $rls$;

-- role_default_permissions (Sprint 1): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.role_default_permissions') IS NOT NULL THEN
    ALTER TABLE giv.role_default_permissions ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS role_default_permissions_p1 ON giv.role_default_permissions;
    CREATE POLICY role_default_permissions_p1 ON giv.role_default_permissions FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS role_default_permissions_p2 ON giv.role_default_permissions;
    CREATE POLICY role_default_permissions_p2 ON giv.role_default_permissions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.role_default_permissions FROM giv_app, giv_service;
    GRANT SELECT ON giv.role_default_permissions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.role_default_permissions TO giv_service;
  END IF;
END $rls$;

-- circle_memberships (Sprint 1): A user sees their own memberships and the members of circles they belong to. Only members with "manage members" add or change members; the creator of a new circle adds themself as primary caregiver. Accepting an invitation and leaving run as the service.
DO $rls$ BEGIN
  IF to_regclass('giv.circle_memberships') IS NOT NULL THEN
    ALTER TABLE giv.circle_memberships ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.circle_memberships FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS circle_memberships_p1 ON giv.circle_memberships;
    CREATE POLICY circle_memberships_p1 ON giv.circle_memberships FOR SELECT TO giv_app USING (user_id = giv.current_user_id() OR giv.is_circle_member(circle_id));
    DROP POLICY IF EXISTS circle_memberships_p2 ON giv.circle_memberships;
    CREATE POLICY circle_memberships_p2 ON giv.circle_memberships FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'circle.manage_members') OR (user_id = giv.current_user_id() AND role_code = 'primary_caregiver' AND EXISTS (SELECT 1 FROM giv.care_circles c WHERE c.id = circle_id AND c.created_by = giv.current_user_id()) AND giv.circle_has_no_members(circle_id)));
    DROP POLICY IF EXISTS circle_memberships_p3 ON giv.circle_memberships;
    CREATE POLICY circle_memberships_p3 ON giv.circle_memberships FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'circle.manage_members')) WITH CHECK (giv.has_circle_permission(circle_id, 'circle.manage_members'));
    DROP POLICY IF EXISTS circle_memberships_p4 ON giv.circle_memberships;
    CREATE POLICY circle_memberships_p4 ON giv.circle_memberships FOR SELECT TO giv_migrator USING (true);
    DROP POLICY IF EXISTS circle_memberships_p5 ON giv.circle_memberships;
    CREATE POLICY circle_memberships_p5 ON giv.circle_memberships FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.circle_memberships FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.circle_memberships TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.circle_memberships TO giv_service;
  END IF;
END $rls$;

-- membership_permissions (Sprint 1): A member sees their own overrides; members with "manage members" see and change all overrides in their circle.
DO $rls$ BEGIN
  IF to_regclass('giv.membership_permissions') IS NOT NULL THEN
    ALTER TABLE giv.membership_permissions ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS membership_permissions_p1 ON giv.membership_permissions;
    CREATE POLICY membership_permissions_p1 ON giv.membership_permissions FOR SELECT TO giv_app USING (EXISTS (SELECT 1 FROM giv.circle_memberships m WHERE m.id = membership_id AND (m.user_id = giv.current_user_id() OR giv.has_circle_permission(m.circle_id, 'circle.manage_members'))));
    DROP POLICY IF EXISTS membership_permissions_p2 ON giv.membership_permissions;
    CREATE POLICY membership_permissions_p2 ON giv.membership_permissions FOR ALL TO giv_app USING (EXISTS (SELECT 1 FROM giv.circle_memberships m WHERE m.id = membership_id AND giv.has_circle_permission(m.circle_id, 'circle.manage_members'))) WITH CHECK (EXISTS (SELECT 1 FROM giv.circle_memberships m WHERE m.id = membership_id AND giv.has_circle_permission(m.circle_id, 'circle.manage_members')));
    DROP POLICY IF EXISTS membership_permissions_p3 ON giv.membership_permissions;
    CREATE POLICY membership_permissions_p3 ON giv.membership_permissions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.membership_permissions FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.membership_permissions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.membership_permissions TO giv_service;
  END IF;
END $rls$;

-- circle_invitations (Sprint 1): Only members with "manage members" see, send or revoke invitations of their circle. The invitee opens the link through the service, which checks the token hash.
DO $rls$ BEGIN
  IF to_regclass('giv.circle_invitations') IS NOT NULL THEN
    ALTER TABLE giv.circle_invitations ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.circle_invitations FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS circle_invitations_p1 ON giv.circle_invitations;
    CREATE POLICY circle_invitations_p1 ON giv.circle_invitations FOR ALL TO giv_app USING (giv.has_circle_permission(circle_id, 'circle.manage_members')) WITH CHECK (giv.has_circle_permission(circle_id, 'circle.manage_members'));
    DROP POLICY IF EXISTS circle_invitations_p2 ON giv.circle_invitations;
    CREATE POLICY circle_invitations_p2 ON giv.circle_invitations FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.circle_invitations FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.circle_invitations TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.circle_invitations TO giv_service;
  END IF;
END $rls$;

-- consent_records (Sprint 1): A user sees and adds only their own consents. Rows are never edited; withdrawing adds revoked_at.
DO $rls$ BEGIN
  IF to_regclass('giv.consent_records') IS NOT NULL THEN
    ALTER TABLE giv.consent_records ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.consent_records FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS consent_records_p1 ON giv.consent_records;
    CREATE POLICY consent_records_p1 ON giv.consent_records FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS consent_records_p2 ON giv.consent_records;
    CREATE POLICY consent_records_p2 ON giv.consent_records FOR INSERT TO giv_app WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS consent_records_p3 ON giv.consent_records;
    CREATE POLICY consent_records_p3 ON giv.consent_records FOR UPDATE TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS consent_records_p4 ON giv.consent_records;
    CREATE POLICY consent_records_p4 ON giv.consent_records FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.consent_records FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.consent_records TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.consent_records TO giv_service;
  END IF;
END $rls$;

-- user_settings (Sprint 1): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.user_settings') IS NOT NULL THEN
    ALTER TABLE giv.user_settings ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.user_settings FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS user_settings_p1 ON giv.user_settings;
    CREATE POLICY user_settings_p1 ON giv.user_settings FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS user_settings_p2 ON giv.user_settings;
    CREATE POLICY user_settings_p2 ON giv.user_settings FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.user_settings FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.user_settings TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.user_settings TO giv_service;
  END IF;
END $rls$;

-- conditions (Sprint 1): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.conditions') IS NOT NULL THEN
    ALTER TABLE giv.conditions ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS conditions_p1 ON giv.conditions;
    CREATE POLICY conditions_p1 ON giv.conditions FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS conditions_p2 ON giv.conditions;
    CREATE POLICY conditions_p2 ON giv.conditions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.conditions FROM giv_app, giv_service;
    GRANT SELECT ON giv.conditions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.conditions TO giv_service;
  END IF;
END $rls$;

-- care_recipient_conditions (Sprint 1): Care Circle members with "circle.view" read; members with "circle.edit_profile" write.
DO $rls$ BEGIN
  IF to_regclass('giv.care_recipient_conditions') IS NOT NULL THEN
    ALTER TABLE giv.care_recipient_conditions ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.care_recipient_conditions FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS care_recipient_conditions_p1 ON giv.care_recipient_conditions;
    CREATE POLICY care_recipient_conditions_p1 ON giv.care_recipient_conditions FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'circle.view'));
    DROP POLICY IF EXISTS care_recipient_conditions_p2 ON giv.care_recipient_conditions;
    CREATE POLICY care_recipient_conditions_p2 ON giv.care_recipient_conditions FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'circle.edit_profile'));
    DROP POLICY IF EXISTS care_recipient_conditions_p3 ON giv.care_recipient_conditions;
    CREATE POLICY care_recipient_conditions_p3 ON giv.care_recipient_conditions FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'circle.edit_profile')) WITH CHECK (giv.has_circle_permission(circle_id, 'circle.edit_profile'));
    DROP POLICY IF EXISTS care_recipient_conditions_p4 ON giv.care_recipient_conditions;
    CREATE POLICY care_recipient_conditions_p4 ON giv.care_recipient_conditions FOR DELETE TO giv_app USING (giv.has_circle_permission(circle_id, 'circle.edit_profile'));
    DROP POLICY IF EXISTS care_recipient_conditions_p5 ON giv.care_recipient_conditions;
    CREATE POLICY care_recipient_conditions_p5 ON giv.care_recipient_conditions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.care_recipient_conditions FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.care_recipient_conditions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.care_recipient_conditions TO giv_service;
  END IF;
END $rls$;

-- survey_definitions (Sprint 1): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.survey_definitions') IS NOT NULL THEN
    ALTER TABLE giv.survey_definitions ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS survey_definitions_p1 ON giv.survey_definitions;
    CREATE POLICY survey_definitions_p1 ON giv.survey_definitions FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS survey_definitions_p2 ON giv.survey_definitions;
    CREATE POLICY survey_definitions_p2 ON giv.survey_definitions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.survey_definitions FROM giv_app, giv_service;
    GRANT SELECT ON giv.survey_definitions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.survey_definitions TO giv_service;
  END IF;
END $rls$;

-- survey_questions (Sprint 1): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.survey_questions') IS NOT NULL THEN
    ALTER TABLE giv.survey_questions ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS survey_questions_p1 ON giv.survey_questions;
    CREATE POLICY survey_questions_p1 ON giv.survey_questions FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS survey_questions_p2 ON giv.survey_questions;
    CREATE POLICY survey_questions_p2 ON giv.survey_questions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.survey_questions FROM giv_app, giv_service;
    GRANT SELECT ON giv.survey_questions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.survey_questions TO giv_service;
  END IF;
END $rls$;

-- survey_question_options (Sprint 1): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.survey_question_options') IS NOT NULL THEN
    ALTER TABLE giv.survey_question_options ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS survey_question_options_p1 ON giv.survey_question_options;
    CREATE POLICY survey_question_options_p1 ON giv.survey_question_options FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS survey_question_options_p2 ON giv.survey_question_options;
    CREATE POLICY survey_question_options_p2 ON giv.survey_question_options FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.survey_question_options FROM giv_app, giv_service;
    GRANT SELECT ON giv.survey_question_options TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.survey_question_options TO giv_service;
  END IF;
END $rls$;

-- survey_responses (Sprint 1): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.survey_responses') IS NOT NULL THEN
    ALTER TABLE giv.survey_responses ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.survey_responses FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS survey_responses_p1 ON giv.survey_responses;
    CREATE POLICY survey_responses_p1 ON giv.survey_responses FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS survey_responses_p2 ON giv.survey_responses;
    CREATE POLICY survey_responses_p2 ON giv.survey_responses FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.survey_responses FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.survey_responses TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.survey_responses TO giv_service;
  END IF;
END $rls$;

-- survey_answers (Sprint 1): Only the user who gave the answers.
DO $rls$ BEGIN
  IF to_regclass('giv.survey_answers') IS NOT NULL THEN
    ALTER TABLE giv.survey_answers ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.survey_answers FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS survey_answers_p1 ON giv.survey_answers;
    CREATE POLICY survey_answers_p1 ON giv.survey_answers FOR ALL TO giv_app USING (EXISTS (SELECT 1 FROM giv.survey_responses r WHERE r.id = response_id AND r.user_id = giv.current_user_id())) WITH CHECK (EXISTS (SELECT 1 FROM giv.survey_responses r WHERE r.id = response_id AND r.user_id = giv.current_user_id()));
    DROP POLICY IF EXISTS survey_answers_p2 ON giv.survey_answers;
    CREATE POLICY survey_answers_p2 ON giv.survey_answers FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.survey_answers FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.survey_answers TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.survey_answers TO giv_service;
  END IF;
END $rls$;

-- caregiver_profiles (Sprint 1): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.caregiver_profiles') IS NOT NULL THEN
    ALTER TABLE giv.caregiver_profiles ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.caregiver_profiles FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS caregiver_profiles_p1 ON giv.caregiver_profiles;
    CREATE POLICY caregiver_profiles_p1 ON giv.caregiver_profiles FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS caregiver_profiles_p2 ON giv.caregiver_profiles;
    CREATE POLICY caregiver_profiles_p2 ON giv.caregiver_profiles FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.caregiver_profiles FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.caregiver_profiles TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.caregiver_profiles TO giv_service;
  END IF;
END $rls$;

-- app_config_entries (Sprint 1): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.app_config_entries') IS NOT NULL THEN
    ALTER TABLE giv.app_config_entries ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS app_config_entries_p1 ON giv.app_config_entries;
    CREATE POLICY app_config_entries_p1 ON giv.app_config_entries FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS app_config_entries_p2 ON giv.app_config_entries;
    CREATE POLICY app_config_entries_p2 ON giv.app_config_entries FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.app_config_entries FROM giv_app, giv_service;
    GRANT SELECT ON giv.app_config_entries TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.app_config_entries TO giv_service;
  END IF;
END $rls$;

-- feature_flags (Sprint 1): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.feature_flags') IS NOT NULL THEN
    ALTER TABLE giv.feature_flags ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS feature_flags_p1 ON giv.feature_flags;
    CREATE POLICY feature_flags_p1 ON giv.feature_flags FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS feature_flags_p2 ON giv.feature_flags;
    CREATE POLICY feature_flags_p2 ON giv.feature_flags FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.feature_flags FROM giv_app, giv_service;
    GRANT SELECT ON giv.feature_flags TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.feature_flags TO giv_service;
  END IF;
END $rls$;

-- feature_flag_overrides (Sprint 1): A user sees overrides for themself and their circles; changes are made by the service.
DO $rls$ BEGIN
  IF to_regclass('giv.feature_flag_overrides') IS NOT NULL THEN
    ALTER TABLE giv.feature_flag_overrides ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS feature_flag_overrides_p1 ON giv.feature_flag_overrides;
    CREATE POLICY feature_flag_overrides_p1 ON giv.feature_flag_overrides FOR SELECT TO giv_app USING (user_id = giv.current_user_id() OR (circle_id IS NOT NULL AND giv.is_circle_member(circle_id)));
    DROP POLICY IF EXISTS feature_flag_overrides_p2 ON giv.feature_flag_overrides;
    CREATE POLICY feature_flag_overrides_p2 ON giv.feature_flag_overrides FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.feature_flag_overrides FROM giv_app, giv_service;
    GRANT SELECT ON giv.feature_flag_overrides TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.feature_flag_overrides TO giv_service;
  END IF;
END $rls$;

-- notification_templates (Sprint 1): No access for the app role. Only the service role (workers, staff tools).
DO $rls$ BEGIN
  IF to_regclass('giv.notification_templates') IS NOT NULL THEN
    ALTER TABLE giv.notification_templates ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS notification_templates_p1 ON giv.notification_templates;
    CREATE POLICY notification_templates_p1 ON giv.notification_templates FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.notification_templates FROM giv_app, giv_service;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.notification_templates TO giv_service;
  END IF;
END $rls$;

-- notification_outbox (Sprint 1): The app may add rows for its own circles and read rows addressed to the signed-in user. Sending is done by the service.
DO $rls$ BEGIN
  IF to_regclass('giv.notification_outbox') IS NOT NULL THEN
    ALTER TABLE giv.notification_outbox ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.notification_outbox FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS notification_outbox_p1 ON giv.notification_outbox;
    CREATE POLICY notification_outbox_p1 ON giv.notification_outbox FOR SELECT TO giv_app USING (recipient_user_id = giv.current_user_id());
    DROP POLICY IF EXISTS notification_outbox_p2 ON giv.notification_outbox;
    CREATE POLICY notification_outbox_p2 ON giv.notification_outbox FOR INSERT TO giv_app WITH CHECK (circle_id IS NULL OR giv.is_circle_member(circle_id));
    DROP POLICY IF EXISTS notification_outbox_p3 ON giv.notification_outbox;
    CREATE POLICY notification_outbox_p3 ON giv.notification_outbox FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.notification_outbox FROM giv_app, giv_service;
    GRANT INSERT, SELECT ON giv.notification_outbox TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.notification_outbox TO giv_service;
  END IF;
END $rls$;

-- notification_deliveries (Sprint 1): No access for the app role. Only the service role (workers, staff tools).
DO $rls$ BEGIN
  IF to_regclass('giv.notification_deliveries') IS NOT NULL THEN
    ALTER TABLE giv.notification_deliveries ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.notification_deliveries FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS notification_deliveries_p1 ON giv.notification_deliveries;
    CREATE POLICY notification_deliveries_p1 ON giv.notification_deliveries FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.notification_deliveries FROM giv_app, giv_service;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.notification_deliveries TO giv_service;
  END IF;
END $rls$;

-- audit_log (Sprint 1): Append-only. Anyone may add a row; only the service (compliance tooling) reads.
DO $rls$ BEGIN
  IF to_regclass('giv.audit_log') IS NOT NULL THEN
    ALTER TABLE giv.audit_log ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.audit_log FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS audit_log_p1 ON giv.audit_log;
    CREATE POLICY audit_log_p1 ON giv.audit_log FOR INSERT TO PUBLIC WITH CHECK (true);
    DROP POLICY IF EXISTS audit_log_p2 ON giv.audit_log;
    CREATE POLICY audit_log_p2 ON giv.audit_log FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.audit_log FROM giv_app, giv_service;
    GRANT INSERT ON giv.audit_log TO giv_app;
    GRANT SELECT, INSERT ON giv.audit_log TO giv_service;
  END IF;
END $rls$;

-- care_contacts (Sprint 2): Care Circle members with "contacts.view" read; members with "contacts.edit" write.
DO $rls$ BEGIN
  IF to_regclass('giv.care_contacts') IS NOT NULL THEN
    ALTER TABLE giv.care_contacts ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.care_contacts FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS care_contacts_p1 ON giv.care_contacts;
    CREATE POLICY care_contacts_p1 ON giv.care_contacts FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'contacts.view'));
    DROP POLICY IF EXISTS care_contacts_p2 ON giv.care_contacts;
    CREATE POLICY care_contacts_p2 ON giv.care_contacts FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'contacts.edit'));
    DROP POLICY IF EXISTS care_contacts_p3 ON giv.care_contacts;
    CREATE POLICY care_contacts_p3 ON giv.care_contacts FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'contacts.edit')) WITH CHECK (giv.has_circle_permission(circle_id, 'contacts.edit'));
    DROP POLICY IF EXISTS care_contacts_p4 ON giv.care_contacts;
    CREATE POLICY care_contacts_p4 ON giv.care_contacts FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.care_contacts FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.care_contacts TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.care_contacts TO giv_service;
  END IF;
END $rls$;

-- medications (Sprint 2): Care Circle members with "medications.view" read; members with "medications.edit" write.
DO $rls$ BEGIN
  IF to_regclass('giv.medications') IS NOT NULL THEN
    ALTER TABLE giv.medications ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.medications FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS medications_p1 ON giv.medications;
    CREATE POLICY medications_p1 ON giv.medications FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.view'));
    DROP POLICY IF EXISTS medications_p2 ON giv.medications;
    CREATE POLICY medications_p2 ON giv.medications FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS medications_p3 ON giv.medications;
    CREATE POLICY medications_p3 ON giv.medications FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.edit')) WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS medications_p4 ON giv.medications;
    CREATE POLICY medications_p4 ON giv.medications FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.medications FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.medications TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.medications TO giv_service;
  END IF;
END $rls$;

-- medication_schedules (Sprint 2): Care Circle members with "medications.view" read; members with "medications.edit" write.
DO $rls$ BEGIN
  IF to_regclass('giv.medication_schedules') IS NOT NULL THEN
    ALTER TABLE giv.medication_schedules ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.medication_schedules FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS medication_schedules_p1 ON giv.medication_schedules;
    CREATE POLICY medication_schedules_p1 ON giv.medication_schedules FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.view'));
    DROP POLICY IF EXISTS medication_schedules_p2 ON giv.medication_schedules;
    CREATE POLICY medication_schedules_p2 ON giv.medication_schedules FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS medication_schedules_p3 ON giv.medication_schedules;
    CREATE POLICY medication_schedules_p3 ON giv.medication_schedules FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.edit')) WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS medication_schedules_p4 ON giv.medication_schedules;
    CREATE POLICY medication_schedules_p4 ON giv.medication_schedules FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.medication_schedules FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.medication_schedules TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.medication_schedules TO giv_service;
  END IF;
END $rls$;

-- dose_events (Sprint 2): Members with "view medications" see doses; members with "record doses" or "edit medications" mark them.
DO $rls$ BEGIN
  IF to_regclass('giv.dose_events') IS NOT NULL THEN
    ALTER TABLE giv.dose_events ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.dose_events FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS dose_events_p1 ON giv.dose_events;
    CREATE POLICY dose_events_p1 ON giv.dose_events FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.view'));
    DROP POLICY IF EXISTS dose_events_p2 ON giv.dose_events;
    CREATE POLICY dose_events_p2 ON giv.dose_events FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'doses.record') OR giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS dose_events_p3 ON giv.dose_events;
    CREATE POLICY dose_events_p3 ON giv.dose_events FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'doses.record') OR giv.has_circle_permission(circle_id, 'medications.edit')) WITH CHECK (giv.has_circle_permission(circle_id, 'doses.record') OR giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS dose_events_p4 ON giv.dose_events;
    CREATE POLICY dose_events_p4 ON giv.dose_events FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.dose_events FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.dose_events TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.dose_events TO giv_service;
  END IF;
END $rls$;

-- medication_refills (Sprint 2): Care Circle members with "medications.view" read; members with "medications.edit" write.
DO $rls$ BEGIN
  IF to_regclass('giv.medication_refills') IS NOT NULL THEN
    ALTER TABLE giv.medication_refills ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.medication_refills FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS medication_refills_p1 ON giv.medication_refills;
    CREATE POLICY medication_refills_p1 ON giv.medication_refills FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.view'));
    DROP POLICY IF EXISTS medication_refills_p2 ON giv.medication_refills;
    CREATE POLICY medication_refills_p2 ON giv.medication_refills FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS medication_refills_p3 ON giv.medication_refills;
    CREATE POLICY medication_refills_p3 ON giv.medication_refills FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.edit')) WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS medication_refills_p4 ON giv.medication_refills;
    CREATE POLICY medication_refills_p4 ON giv.medication_refills FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.medication_refills FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.medication_refills TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.medication_refills TO giv_service;
  END IF;
END $rls$;

-- schedule_item_types (Sprint 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.schedule_item_types') IS NOT NULL THEN
    ALTER TABLE giv.schedule_item_types ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS schedule_item_types_p1 ON giv.schedule_item_types;
    CREATE POLICY schedule_item_types_p1 ON giv.schedule_item_types FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS schedule_item_types_p2 ON giv.schedule_item_types;
    CREATE POLICY schedule_item_types_p2 ON giv.schedule_item_types FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.schedule_item_types FROM giv_app, giv_service;
    GRANT SELECT ON giv.schedule_item_types TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.schedule_item_types TO giv_service;
  END IF;
END $rls$;

-- schedule_items (Sprint 2): Circle items: members with "view schedule" see them, members with "edit schedule" change them. Private items: only their owner.
DO $rls$ BEGIN
  IF to_regclass('giv.schedule_items') IS NOT NULL THEN
    ALTER TABLE giv.schedule_items ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.schedule_items FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS schedule_items_p1 ON giv.schedule_items;
    CREATE POLICY schedule_items_p1 ON giv.schedule_items FOR SELECT TO giv_app USING ((visibility = 'private' AND owner_user_id = giv.current_user_id()) OR (visibility = 'circle' AND giv.has_circle_permission(circle_id, 'schedule.view')));
    DROP POLICY IF EXISTS schedule_items_p2 ON giv.schedule_items;
    CREATE POLICY schedule_items_p2 ON giv.schedule_items FOR INSERT TO giv_app WITH CHECK ((visibility = 'private' AND owner_user_id = giv.current_user_id()) OR (visibility = 'circle' AND giv.has_circle_permission(circle_id, 'schedule.edit')));
    DROP POLICY IF EXISTS schedule_items_p3 ON giv.schedule_items;
    CREATE POLICY schedule_items_p3 ON giv.schedule_items FOR UPDATE TO giv_app USING ((visibility = 'private' AND owner_user_id = giv.current_user_id()) OR (visibility = 'circle' AND giv.has_circle_permission(circle_id, 'schedule.edit'))) WITH CHECK ((visibility = 'private' AND owner_user_id = giv.current_user_id()) OR (visibility = 'circle' AND giv.has_circle_permission(circle_id, 'schedule.edit')));
    DROP POLICY IF EXISTS schedule_items_p4 ON giv.schedule_items;
    CREATE POLICY schedule_items_p4 ON giv.schedule_items FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.schedule_items FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.schedule_items TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.schedule_items TO giv_service;
  END IF;
END $rls$;

-- schedule_item_status_history (Sprint 2): Follows the item: whoever can see the item can see its history.
DO $rls$ BEGIN
  IF to_regclass('giv.schedule_item_status_history') IS NOT NULL THEN
    ALTER TABLE giv.schedule_item_status_history ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.schedule_item_status_history FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS schedule_item_status_history_p1 ON giv.schedule_item_status_history;
    CREATE POLICY schedule_item_status_history_p1 ON giv.schedule_item_status_history FOR SELECT TO giv_app USING (EXISTS (SELECT 1 FROM giv.schedule_items i WHERE i.id = item_id));
    DROP POLICY IF EXISTS schedule_item_status_history_p2 ON giv.schedule_item_status_history;
    CREATE POLICY schedule_item_status_history_p2 ON giv.schedule_item_status_history FOR INSERT TO giv_app WITH CHECK (changed_by = giv.current_user_id() AND EXISTS (SELECT 1 FROM giv.schedule_items i WHERE i.id = item_id));
    DROP POLICY IF EXISTS schedule_item_status_history_p3 ON giv.schedule_item_status_history;
    CREATE POLICY schedule_item_status_history_p3 ON giv.schedule_item_status_history FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.schedule_item_status_history FROM giv_app, giv_service;
    GRANT INSERT, SELECT ON giv.schedule_item_status_history TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.schedule_item_status_history TO giv_service;
  END IF;
END $rls$;

-- message_threads (Sprint 2): Only people in the conversation.
DO $rls$ BEGIN
  IF to_regclass('giv.message_threads') IS NOT NULL THEN
    ALTER TABLE giv.message_threads ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.message_threads FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS message_threads_p1 ON giv.message_threads;
    CREATE POLICY message_threads_p1 ON giv.message_threads FOR SELECT TO giv_app USING (giv.is_thread_participant(id) OR created_by = giv.current_user_id());
    DROP POLICY IF EXISTS message_threads_p2 ON giv.message_threads;
    CREATE POLICY message_threads_p2 ON giv.message_threads FOR INSERT TO giv_app WITH CHECK (created_by = giv.current_user_id() AND (circle_id IS NULL OR giv.has_circle_permission(circle_id, 'messages.use')));
    DROP POLICY IF EXISTS message_threads_p3 ON giv.message_threads;
    CREATE POLICY message_threads_p3 ON giv.message_threads FOR UPDATE TO giv_app USING (giv.is_thread_participant(id)) WITH CHECK (giv.is_thread_participant(id));
    DROP POLICY IF EXISTS message_threads_p4 ON giv.message_threads;
    CREATE POLICY message_threads_p4 ON giv.message_threads FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.message_threads FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.message_threads TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.message_threads TO giv_service;
  END IF;
END $rls$;

-- thread_participants (Sprint 2): People in the conversation see who else is in it. The creator or a participant adds people; each person updates only their own row.
DO $rls$ BEGIN
  IF to_regclass('giv.thread_participants') IS NOT NULL THEN
    ALTER TABLE giv.thread_participants ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.thread_participants FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS thread_participants_p1 ON giv.thread_participants;
    CREATE POLICY thread_participants_p1 ON giv.thread_participants FOR SELECT TO giv_app USING (user_id = giv.current_user_id() OR giv.is_thread_participant(thread_id));
    DROP POLICY IF EXISTS thread_participants_p2 ON giv.thread_participants;
    CREATE POLICY thread_participants_p2 ON giv.thread_participants FOR INSERT TO giv_app WITH CHECK (giv.is_thread_participant(thread_id) OR EXISTS (SELECT 1 FROM giv.message_threads th WHERE th.id = thread_id AND th.created_by = giv.current_user_id()));
    DROP POLICY IF EXISTS thread_participants_p3 ON giv.thread_participants;
    CREATE POLICY thread_participants_p3 ON giv.thread_participants FOR UPDATE TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS thread_participants_p4 ON giv.thread_participants;
    CREATE POLICY thread_participants_p4 ON giv.thread_participants FOR SELECT TO giv_migrator USING (true);
    DROP POLICY IF EXISTS thread_participants_p5 ON giv.thread_participants;
    CREATE POLICY thread_participants_p5 ON giv.thread_participants FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.thread_participants FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.thread_participants TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.thread_participants TO giv_service;
  END IF;
END $rls$;

-- messages (Sprint 2): Only people in the conversation read; only the sender writes or edits their message.
DO $rls$ BEGIN
  IF to_regclass('giv.messages') IS NOT NULL THEN
    ALTER TABLE giv.messages ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.messages FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS messages_p1 ON giv.messages;
    CREATE POLICY messages_p1 ON giv.messages FOR SELECT TO giv_app USING (giv.is_thread_participant(thread_id));
    DROP POLICY IF EXISTS messages_p2 ON giv.messages;
    CREATE POLICY messages_p2 ON giv.messages FOR INSERT TO giv_app WITH CHECK (sender_user_id = giv.current_user_id() AND giv.is_thread_participant(thread_id));
    DROP POLICY IF EXISTS messages_p3 ON giv.messages;
    CREATE POLICY messages_p3 ON giv.messages FOR UPDATE TO giv_app USING (sender_user_id = giv.current_user_id()) WITH CHECK (sender_user_id = giv.current_user_id());
    DROP POLICY IF EXISTS messages_p4 ON giv.messages;
    CREATE POLICY messages_p4 ON giv.messages FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.messages FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.messages TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.messages TO giv_service;
  END IF;
END $rls$;

-- message_receipts (Sprint 2): People in the conversation see receipts; each person writes only their own.
DO $rls$ BEGIN
  IF to_regclass('giv.message_receipts') IS NOT NULL THEN
    ALTER TABLE giv.message_receipts ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.message_receipts FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS message_receipts_p1 ON giv.message_receipts;
    CREATE POLICY message_receipts_p1 ON giv.message_receipts FOR SELECT TO giv_app USING (user_id = giv.current_user_id() OR EXISTS (SELECT 1 FROM giv.messages m WHERE m.id = message_id));
    DROP POLICY IF EXISTS message_receipts_p2 ON giv.message_receipts;
    CREATE POLICY message_receipts_p2 ON giv.message_receipts FOR INSERT TO giv_app WITH CHECK (user_id = giv.current_user_id() AND EXISTS (SELECT 1 FROM giv.messages m WHERE m.id = message_id));
    DROP POLICY IF EXISTS message_receipts_p3 ON giv.message_receipts;
    CREATE POLICY message_receipts_p3 ON giv.message_receipts FOR UPDATE TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS message_receipts_p4 ON giv.message_receipts;
    CREATE POLICY message_receipts_p4 ON giv.message_receipts FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.message_receipts FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.message_receipts TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.message_receipts TO giv_service;
  END IF;
END $rls$;

-- notification_categories (Sprint 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.notification_categories') IS NOT NULL THEN
    ALTER TABLE giv.notification_categories ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS notification_categories_p1 ON giv.notification_categories;
    CREATE POLICY notification_categories_p1 ON giv.notification_categories FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS notification_categories_p2 ON giv.notification_categories;
    CREATE POLICY notification_categories_p2 ON giv.notification_categories FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.notification_categories FROM giv_app, giv_service;
    GRANT SELECT ON giv.notification_categories TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.notification_categories TO giv_service;
  END IF;
END $rls$;

-- notification_preferences (Sprint 2): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.notification_preferences') IS NOT NULL THEN
    ALTER TABLE giv.notification_preferences ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.notification_preferences FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS notification_preferences_p1 ON giv.notification_preferences;
    CREATE POLICY notification_preferences_p1 ON giv.notification_preferences FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS notification_preferences_p2 ON giv.notification_preferences;
    CREATE POLICY notification_preferences_p2 ON giv.notification_preferences FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.notification_preferences FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.notification_preferences TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.notification_preferences TO giv_service;
  END IF;
END $rls$;

-- notification_settings (Sprint 2): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.notification_settings') IS NOT NULL THEN
    ALTER TABLE giv.notification_settings ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.notification_settings FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS notification_settings_p1 ON giv.notification_settings;
    CREATE POLICY notification_settings_p1 ON giv.notification_settings FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS notification_settings_p2 ON giv.notification_settings;
    CREATE POLICY notification_settings_p2 ON giv.notification_settings FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.notification_settings FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.notification_settings TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.notification_settings TO giv_service;
  END IF;
END $rls$;

-- schedule_item_participants (Sprint 3): Whoever can see the item sees its people; whoever can edit the item changes them; an invited user updates their own reply.
DO $rls$ BEGIN
  IF to_regclass('giv.schedule_item_participants') IS NOT NULL THEN
    ALTER TABLE giv.schedule_item_participants ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.schedule_item_participants FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS schedule_item_participants_p1 ON giv.schedule_item_participants;
    CREATE POLICY schedule_item_participants_p1 ON giv.schedule_item_participants FOR SELECT TO giv_app USING (user_id = giv.current_user_id() OR EXISTS (SELECT 1 FROM giv.schedule_items i WHERE i.id = item_id));
    DROP POLICY IF EXISTS schedule_item_participants_p2 ON giv.schedule_item_participants;
    CREATE POLICY schedule_item_participants_p2 ON giv.schedule_item_participants FOR INSERT TO giv_app WITH CHECK (EXISTS (SELECT 1 FROM giv.schedule_items i WHERE i.id = item_id AND (i.owner_user_id = giv.current_user_id() OR giv.has_circle_permission(i.circle_id, 'schedule.edit'))));
    DROP POLICY IF EXISTS schedule_item_participants_p3 ON giv.schedule_item_participants;
    CREATE POLICY schedule_item_participants_p3 ON giv.schedule_item_participants FOR UPDATE TO giv_app USING (user_id = giv.current_user_id() OR EXISTS (SELECT 1 FROM giv.schedule_items i WHERE i.id = item_id AND (i.owner_user_id = giv.current_user_id() OR giv.has_circle_permission(i.circle_id, 'schedule.edit')))) WITH CHECK (true);
    DROP POLICY IF EXISTS schedule_item_participants_p4 ON giv.schedule_item_participants;
    CREATE POLICY schedule_item_participants_p4 ON giv.schedule_item_participants FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.schedule_item_participants FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.schedule_item_participants TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.schedule_item_participants TO giv_service;
  END IF;
END $rls$;

-- calendar_connections (Sprint 3): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.calendar_connections') IS NOT NULL THEN
    ALTER TABLE giv.calendar_connections ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.calendar_connections FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS calendar_connections_p1 ON giv.calendar_connections;
    CREATE POLICY calendar_connections_p1 ON giv.calendar_connections FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS calendar_connections_p2 ON giv.calendar_connections;
    CREATE POLICY calendar_connections_p2 ON giv.calendar_connections FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.calendar_connections FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.calendar_connections TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.calendar_connections TO giv_service;
  END IF;
END $rls$;

-- external_calendars (Sprint 3): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.external_calendars') IS NOT NULL THEN
    ALTER TABLE giv.external_calendars ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.external_calendars FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS external_calendars_p1 ON giv.external_calendars;
    CREATE POLICY external_calendars_p1 ON giv.external_calendars FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS external_calendars_p2 ON giv.external_calendars;
    CREATE POLICY external_calendars_p2 ON giv.external_calendars FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.external_calendars FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.external_calendars TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.external_calendars TO giv_service;
  END IF;
END $rls$;

-- calendar_sync_links (Sprint 3): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.calendar_sync_links') IS NOT NULL THEN
    ALTER TABLE giv.calendar_sync_links ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.calendar_sync_links FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS calendar_sync_links_p1 ON giv.calendar_sync_links;
    CREATE POLICY calendar_sync_links_p1 ON giv.calendar_sync_links FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS calendar_sync_links_p2 ON giv.calendar_sync_links;
    CREATE POLICY calendar_sync_links_p2 ON giv.calendar_sync_links FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.calendar_sync_links FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.calendar_sync_links TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.calendar_sync_links TO giv_service;
  END IF;
END $rls$;

-- checkin_definitions (Sprint 3): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.checkin_definitions') IS NOT NULL THEN
    ALTER TABLE giv.checkin_definitions ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS checkin_definitions_p1 ON giv.checkin_definitions;
    CREATE POLICY checkin_definitions_p1 ON giv.checkin_definitions FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS checkin_definitions_p2 ON giv.checkin_definitions;
    CREATE POLICY checkin_definitions_p2 ON giv.checkin_definitions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.checkin_definitions FROM giv_app, giv_service;
    GRANT SELECT ON giv.checkin_definitions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.checkin_definitions TO giv_service;
  END IF;
END $rls$;

-- checkin_dimensions (Sprint 3): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.checkin_dimensions') IS NOT NULL THEN
    ALTER TABLE giv.checkin_dimensions ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS checkin_dimensions_p1 ON giv.checkin_dimensions;
    CREATE POLICY checkin_dimensions_p1 ON giv.checkin_dimensions FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS checkin_dimensions_p2 ON giv.checkin_dimensions;
    CREATE POLICY checkin_dimensions_p2 ON giv.checkin_dimensions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.checkin_dimensions FROM giv_app, giv_service;
    GRANT SELECT ON giv.checkin_dimensions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.checkin_dimensions TO giv_service;
  END IF;
END $rls$;

-- checkins (Sprint 3): A check-in about yourself is visible only to you. A check-in about the person cared for is visible to members with "view recipient check-ins".
DO $rls$ BEGIN
  IF to_regclass('giv.checkins') IS NOT NULL THEN
    ALTER TABLE giv.checkins ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.checkins FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS checkins_p1 ON giv.checkins;
    CREATE POLICY checkins_p1 ON giv.checkins FOR SELECT TO giv_app USING (user_id = giv.current_user_id() OR (subject = 'care_recipient' AND giv.has_circle_permission(circle_id, 'recipient_checkins.view')));
    DROP POLICY IF EXISTS checkins_p2 ON giv.checkins;
    CREATE POLICY checkins_p2 ON giv.checkins FOR INSERT TO giv_app WITH CHECK (user_id = giv.current_user_id() AND (subject = 'self' OR giv.has_circle_permission(circle_id, 'recipient_checkins.edit')));
    DROP POLICY IF EXISTS checkins_p3 ON giv.checkins;
    CREATE POLICY checkins_p3 ON giv.checkins FOR UPDATE TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS checkins_p4 ON giv.checkins;
    CREATE POLICY checkins_p4 ON giv.checkins FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.checkins FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.checkins TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.checkins TO giv_service;
  END IF;
END $rls$;

-- checkin_answers (Sprint 3): Follows the check-in.
DO $rls$ BEGIN
  IF to_regclass('giv.checkin_answers') IS NOT NULL THEN
    ALTER TABLE giv.checkin_answers ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.checkin_answers FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS checkin_answers_p1 ON giv.checkin_answers;
    CREATE POLICY checkin_answers_p1 ON giv.checkin_answers FOR SELECT TO giv_app USING (EXISTS (SELECT 1 FROM giv.checkins c WHERE c.id = checkin_id));
    DROP POLICY IF EXISTS checkin_answers_p2 ON giv.checkin_answers;
    CREATE POLICY checkin_answers_p2 ON giv.checkin_answers FOR ALL TO giv_app USING (EXISTS (SELECT 1 FROM giv.checkins c WHERE c.id = checkin_id AND c.user_id = giv.current_user_id())) WITH CHECK (EXISTS (SELECT 1 FROM giv.checkins c WHERE c.id = checkin_id AND c.user_id = giv.current_user_id()));
    DROP POLICY IF EXISTS checkin_answers_p3 ON giv.checkin_answers;
    CREATE POLICY checkin_answers_p3 ON giv.checkin_answers FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.checkin_answers FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.checkin_answers TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.checkin_answers TO giv_service;
  END IF;
END $rls$;

-- scoring_rule_sets (Sprint 3): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.scoring_rule_sets') IS NOT NULL THEN
    ALTER TABLE giv.scoring_rule_sets ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS scoring_rule_sets_p1 ON giv.scoring_rule_sets;
    CREATE POLICY scoring_rule_sets_p1 ON giv.scoring_rule_sets FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS scoring_rule_sets_p2 ON giv.scoring_rule_sets;
    CREATE POLICY scoring_rule_sets_p2 ON giv.scoring_rule_sets FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.scoring_rule_sets FROM giv_app, giv_service;
    GRANT SELECT ON giv.scoring_rule_sets TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.scoring_rule_sets TO giv_service;
  END IF;
END $rls$;

-- score_bands (Sprint 3): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.score_bands') IS NOT NULL THEN
    ALTER TABLE giv.score_bands ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS score_bands_p1 ON giv.score_bands;
    CREATE POLICY score_bands_p1 ON giv.score_bands FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS score_bands_p2 ON giv.score_bands;
    CREATE POLICY score_bands_p2 ON giv.score_bands FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.score_bands FROM giv_app, giv_service;
    GRANT SELECT ON giv.score_bands TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.score_bands TO giv_service;
  END IF;
END $rls$;

-- wellbeing_scores (Sprint 3): Only the user it belongs to (user_id = signed-in user); read-only for the app, written by the service.
DO $rls$ BEGIN
  IF to_regclass('giv.wellbeing_scores') IS NOT NULL THEN
    ALTER TABLE giv.wellbeing_scores ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.wellbeing_scores FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS wellbeing_scores_p1 ON giv.wellbeing_scores;
    CREATE POLICY wellbeing_scores_p1 ON giv.wellbeing_scores FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS wellbeing_scores_p2 ON giv.wellbeing_scores;
    CREATE POLICY wellbeing_scores_p2 ON giv.wellbeing_scores FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.wellbeing_scores FROM giv_app, giv_service;
    GRANT SELECT ON giv.wellbeing_scores TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.wellbeing_scores TO giv_service;
  END IF;
END $rls$;

-- user_streaks (Sprint 3): Only the user it belongs to (user_id = signed-in user); read-only for the app, written by the service.
DO $rls$ BEGIN
  IF to_regclass('giv.user_streaks') IS NOT NULL THEN
    ALTER TABLE giv.user_streaks ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.user_streaks FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS user_streaks_p1 ON giv.user_streaks;
    CREATE POLICY user_streaks_p1 ON giv.user_streaks FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS user_streaks_p2 ON giv.user_streaks;
    CREATE POLICY user_streaks_p2 ON giv.user_streaks FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.user_streaks FROM giv_app, giv_service;
    GRANT SELECT ON giv.user_streaks TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.user_streaks TO giv_service;
  END IF;
END $rls$;

-- ai_model_configs (Sprint 3): No access for the app role. Only the service role (workers, staff tools).
DO $rls$ BEGIN
  IF to_regclass('giv.ai_model_configs') IS NOT NULL THEN
    ALTER TABLE giv.ai_model_configs ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS ai_model_configs_p1 ON giv.ai_model_configs;
    CREATE POLICY ai_model_configs_p1 ON giv.ai_model_configs FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.ai_model_configs FROM giv_app, giv_service;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.ai_model_configs TO giv_service;
  END IF;
END $rls$;

-- sam_prompt_versions (Sprint 3): No access for the app role. Only the service role (workers, staff tools).
DO $rls$ BEGIN
  IF to_regclass('giv.sam_prompt_versions') IS NOT NULL THEN
    ALTER TABLE giv.sam_prompt_versions ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS sam_prompt_versions_p1 ON giv.sam_prompt_versions;
    CREATE POLICY sam_prompt_versions_p1 ON giv.sam_prompt_versions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.sam_prompt_versions FROM giv_app, giv_service;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.sam_prompt_versions TO giv_service;
  END IF;
END $rls$;

-- sam_conversations (Sprint 3): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.sam_conversations') IS NOT NULL THEN
    ALTER TABLE giv.sam_conversations ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.sam_conversations FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS sam_conversations_p1 ON giv.sam_conversations;
    CREATE POLICY sam_conversations_p1 ON giv.sam_conversations FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS sam_conversations_p2 ON giv.sam_conversations;
    CREATE POLICY sam_conversations_p2 ON giv.sam_conversations FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.sam_conversations FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.sam_conversations TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.sam_conversations TO giv_service;
  END IF;
END $rls$;

-- sam_messages (Sprint 3): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.sam_messages') IS NOT NULL THEN
    ALTER TABLE giv.sam_messages ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.sam_messages FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS sam_messages_p1 ON giv.sam_messages;
    CREATE POLICY sam_messages_p1 ON giv.sam_messages FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS sam_messages_p2 ON giv.sam_messages;
    CREATE POLICY sam_messages_p2 ON giv.sam_messages FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.sam_messages FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.sam_messages TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.sam_messages TO giv_service;
  END IF;
END $rls$;

-- sam_safety_events (Sprint 3): The app can add an event for the signed-in user; only the service reads.
DO $rls$ BEGIN
  IF to_regclass('giv.sam_safety_events') IS NOT NULL THEN
    ALTER TABLE giv.sam_safety_events ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.sam_safety_events FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS sam_safety_events_p1 ON giv.sam_safety_events;
    CREATE POLICY sam_safety_events_p1 ON giv.sam_safety_events FOR INSERT TO giv_app WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS sam_safety_events_p2 ON giv.sam_safety_events;
    CREATE POLICY sam_safety_events_p2 ON giv.sam_safety_events FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.sam_safety_events FROM giv_app, giv_service;
    GRANT INSERT ON giv.sam_safety_events TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.sam_safety_events TO giv_service;
  END IF;
END $rls$;

-- job_runs (Sprint 3): No access for the app role. Only the service role (workers, staff tools).
DO $rls$ BEGIN
  IF to_regclass('giv.job_runs') IS NOT NULL THEN
    ALTER TABLE giv.job_runs ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS job_runs_p1 ON giv.job_runs;
    CREATE POLICY job_runs_p1 ON giv.job_runs FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.job_runs FROM giv_app, giv_service;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.job_runs TO giv_service;
  END IF;
END $rls$;

-- sam_message_sources (Sprint 4): Only the user whose conversation it is.
DO $rls$ BEGIN
  IF to_regclass('giv.sam_message_sources') IS NOT NULL THEN
    ALTER TABLE giv.sam_message_sources ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.sam_message_sources FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS sam_message_sources_p1 ON giv.sam_message_sources;
    CREATE POLICY sam_message_sources_p1 ON giv.sam_message_sources FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS sam_message_sources_p2 ON giv.sam_message_sources;
    CREATE POLICY sam_message_sources_p2 ON giv.sam_message_sources FOR INSERT TO giv_app WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS sam_message_sources_p3 ON giv.sam_message_sources;
    CREATE POLICY sam_message_sources_p3 ON giv.sam_message_sources FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.sam_message_sources FROM giv_app, giv_service;
    GRANT INSERT, SELECT ON giv.sam_message_sources TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.sam_message_sources TO giv_service;
  END IF;
END $rls$;

-- sam_daily_summaries (Sprint 4): Only the user it belongs to (user_id = signed-in user); read-only for the app, written by the service.
DO $rls$ BEGIN
  IF to_regclass('giv.sam_daily_summaries') IS NOT NULL THEN
    ALTER TABLE giv.sam_daily_summaries ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.sam_daily_summaries FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS sam_daily_summaries_p1 ON giv.sam_daily_summaries;
    CREATE POLICY sam_daily_summaries_p1 ON giv.sam_daily_summaries FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS sam_daily_summaries_p2 ON giv.sam_daily_summaries;
    CREATE POLICY sam_daily_summaries_p2 ON giv.sam_daily_summaries FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.sam_daily_summaries FROM giv_app, giv_service;
    GRANT SELECT ON giv.sam_daily_summaries TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.sam_daily_summaries TO giv_service;
  END IF;
END $rls$;

-- medication_label_scans (Phase 2): Care Circle members with "medications.view" read; members with "medications.edit" write.
DO $rls$ BEGIN
  IF to_regclass('giv.medication_label_scans') IS NOT NULL THEN
    ALTER TABLE giv.medication_label_scans ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.medication_label_scans FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS medication_label_scans_p1 ON giv.medication_label_scans;
    CREATE POLICY medication_label_scans_p1 ON giv.medication_label_scans FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.view'));
    DROP POLICY IF EXISTS medication_label_scans_p2 ON giv.medication_label_scans;
    CREATE POLICY medication_label_scans_p2 ON giv.medication_label_scans FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS medication_label_scans_p3 ON giv.medication_label_scans;
    CREATE POLICY medication_label_scans_p3 ON giv.medication_label_scans FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.edit')) WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS medication_label_scans_p4 ON giv.medication_label_scans;
    CREATE POLICY medication_label_scans_p4 ON giv.medication_label_scans FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.medication_label_scans FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.medication_label_scans TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.medication_label_scans TO giv_service;
  END IF;
END $rls$;

-- pharmacy_links (Phase 2): Care Circle members with "medications.view" read; members with "medications.edit" write.
DO $rls$ BEGIN
  IF to_regclass('giv.pharmacy_links') IS NOT NULL THEN
    ALTER TABLE giv.pharmacy_links ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.pharmacy_links FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS pharmacy_links_p1 ON giv.pharmacy_links;
    CREATE POLICY pharmacy_links_p1 ON giv.pharmacy_links FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.view'));
    DROP POLICY IF EXISTS pharmacy_links_p2 ON giv.pharmacy_links;
    CREATE POLICY pharmacy_links_p2 ON giv.pharmacy_links FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS pharmacy_links_p3 ON giv.pharmacy_links;
    CREATE POLICY pharmacy_links_p3 ON giv.pharmacy_links FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.edit')) WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS pharmacy_links_p4 ON giv.pharmacy_links;
    CREATE POLICY pharmacy_links_p4 ON giv.pharmacy_links FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.pharmacy_links FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.pharmacy_links TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.pharmacy_links TO giv_service;
  END IF;
END $rls$;

-- refill_requests (Phase 2): Care Circle members with "medications.view" read; members with "medications.edit" write.
DO $rls$ BEGIN
  IF to_regclass('giv.refill_requests') IS NOT NULL THEN
    ALTER TABLE giv.refill_requests ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.refill_requests FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS refill_requests_p1 ON giv.refill_requests;
    CREATE POLICY refill_requests_p1 ON giv.refill_requests FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.view'));
    DROP POLICY IF EXISTS refill_requests_p2 ON giv.refill_requests;
    CREATE POLICY refill_requests_p2 ON giv.refill_requests FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS refill_requests_p3 ON giv.refill_requests;
    CREATE POLICY refill_requests_p3 ON giv.refill_requests FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'medications.edit')) WITH CHECK (giv.has_circle_permission(circle_id, 'medications.edit'));
    DROP POLICY IF EXISTS refill_requests_p4 ON giv.refill_requests;
    CREATE POLICY refill_requests_p4 ON giv.refill_requests FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.refill_requests FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.refill_requests TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.refill_requests TO giv_service;
  END IF;
END $rls$;

-- recipient_daily_notes (Phase 2): Care Circle members with "recipient_checkins.view" read; members with "recipient_notes.edit" write.
DO $rls$ BEGIN
  IF to_regclass('giv.recipient_daily_notes') IS NOT NULL THEN
    ALTER TABLE giv.recipient_daily_notes ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.recipient_daily_notes FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS recipient_daily_notes_p1 ON giv.recipient_daily_notes;
    CREATE POLICY recipient_daily_notes_p1 ON giv.recipient_daily_notes FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'recipient_checkins.view'));
    DROP POLICY IF EXISTS recipient_daily_notes_p2 ON giv.recipient_daily_notes;
    CREATE POLICY recipient_daily_notes_p2 ON giv.recipient_daily_notes FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'recipient_notes.edit'));
    DROP POLICY IF EXISTS recipient_daily_notes_p3 ON giv.recipient_daily_notes;
    CREATE POLICY recipient_daily_notes_p3 ON giv.recipient_daily_notes FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'recipient_notes.edit')) WITH CHECK (giv.has_circle_permission(circle_id, 'recipient_notes.edit'));
    DROP POLICY IF EXISTS recipient_daily_notes_p4 ON giv.recipient_daily_notes;
    CREATE POLICY recipient_daily_notes_p4 ON giv.recipient_daily_notes FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.recipient_daily_notes FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.recipient_daily_notes TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.recipient_daily_notes TO giv_service;
  END IF;
END $rls$;

-- reminders (Phase 2): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.reminders') IS NOT NULL THEN
    ALTER TABLE giv.reminders ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.reminders FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS reminders_p1 ON giv.reminders;
    CREATE POLICY reminders_p1 ON giv.reminders FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS reminders_p2 ON giv.reminders;
    CREATE POLICY reminders_p2 ON giv.reminders FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.reminders FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.reminders TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.reminders TO giv_service;
  END IF;
END $rls$;

-- message_attachments (Phase 2): Only people in the conversation; added by the sender of the message.
DO $rls$ BEGIN
  IF to_regclass('giv.message_attachments') IS NOT NULL THEN
    ALTER TABLE giv.message_attachments ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.message_attachments FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS message_attachments_p1 ON giv.message_attachments;
    CREATE POLICY message_attachments_p1 ON giv.message_attachments FOR SELECT TO giv_app USING (giv.is_thread_participant(thread_id));
    DROP POLICY IF EXISTS message_attachments_p2 ON giv.message_attachments;
    CREATE POLICY message_attachments_p2 ON giv.message_attachments FOR INSERT TO giv_app WITH CHECK (EXISTS (SELECT 1 FROM giv.messages m WHERE m.id = message_id AND m.sender_user_id = giv.current_user_id()));
    DROP POLICY IF EXISTS message_attachments_p3 ON giv.message_attachments;
    CREATE POLICY message_attachments_p3 ON giv.message_attachments FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.message_attachments FROM giv_app, giv_service;
    GRANT INSERT, SELECT ON giv.message_attachments TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.message_attachments TO giv_service;
  END IF;
END $rls$;

-- call_sessions (Phase 2): Only people in the conversation.
DO $rls$ BEGIN
  IF to_regclass('giv.call_sessions') IS NOT NULL THEN
    ALTER TABLE giv.call_sessions ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.call_sessions FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS call_sessions_p1 ON giv.call_sessions;
    CREATE POLICY call_sessions_p1 ON giv.call_sessions FOR SELECT TO giv_app USING (giv.is_thread_participant(thread_id));
    DROP POLICY IF EXISTS call_sessions_p2 ON giv.call_sessions;
    CREATE POLICY call_sessions_p2 ON giv.call_sessions FOR INSERT TO giv_app WITH CHECK (started_by = giv.current_user_id() AND giv.is_thread_participant(thread_id));
    DROP POLICY IF EXISTS call_sessions_p3 ON giv.call_sessions;
    CREATE POLICY call_sessions_p3 ON giv.call_sessions FOR UPDATE TO giv_app USING (giv.is_thread_participant(thread_id)) WITH CHECK (giv.is_thread_participant(thread_id));
    DROP POLICY IF EXISTS call_sessions_p4 ON giv.call_sessions;
    CREATE POLICY call_sessions_p4 ON giv.call_sessions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.call_sessions FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.call_sessions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.call_sessions TO giv_service;
  END IF;
END $rls$;

-- sam_action_requests (Phase 2): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.sam_action_requests') IS NOT NULL THEN
    ALTER TABLE giv.sam_action_requests ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.sam_action_requests FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS sam_action_requests_p1 ON giv.sam_action_requests;
    CREATE POLICY sam_action_requests_p1 ON giv.sam_action_requests FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS sam_action_requests_p2 ON giv.sam_action_requests;
    CREATE POLICY sam_action_requests_p2 ON giv.sam_action_requests FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.sam_action_requests FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.sam_action_requests TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.sam_action_requests TO giv_service;
  END IF;
END $rls$;

-- sam_memory_items (Phase 2): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.sam_memory_items') IS NOT NULL THEN
    ALTER TABLE giv.sam_memory_items ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.sam_memory_items FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS sam_memory_items_p1 ON giv.sam_memory_items;
    CREATE POLICY sam_memory_items_p1 ON giv.sam_memory_items FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS sam_memory_items_p2 ON giv.sam_memory_items;
    CREATE POLICY sam_memory_items_p2 ON giv.sam_memory_items FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.sam_memory_items FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.sam_memory_items TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.sam_memory_items TO giv_service;
  END IF;
END $rls$;

-- sam_message_attachments (Phase 2): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.sam_message_attachments') IS NOT NULL THEN
    ALTER TABLE giv.sam_message_attachments ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.sam_message_attachments FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS sam_message_attachments_p1 ON giv.sam_message_attachments;
    CREATE POLICY sam_message_attachments_p1 ON giv.sam_message_attachments FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS sam_message_attachments_p2 ON giv.sam_message_attachments;
    CREATE POLICY sam_message_attachments_p2 ON giv.sam_message_attachments FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.sam_message_attachments FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.sam_message_attachments TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.sam_message_attachments TO giv_service;
  END IF;
END $rls$;

-- sam_notes (Phase 2): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.sam_notes') IS NOT NULL THEN
    ALTER TABLE giv.sam_notes ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.sam_notes FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS sam_notes_p1 ON giv.sam_notes;
    CREATE POLICY sam_notes_p1 ON giv.sam_notes FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS sam_notes_p2 ON giv.sam_notes;
    CREATE POLICY sam_notes_p2 ON giv.sam_notes FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.sam_notes FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.sam_notes TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.sam_notes TO giv_service;
  END IF;
END $rls$;

-- mood_tags (Phase 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.mood_tags') IS NOT NULL THEN
    ALTER TABLE giv.mood_tags ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS mood_tags_p1 ON giv.mood_tags;
    CREATE POLICY mood_tags_p1 ON giv.mood_tags FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS mood_tags_p2 ON giv.mood_tags;
    CREATE POLICY mood_tags_p2 ON giv.mood_tags FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.mood_tags FROM giv_app, giv_service;
    GRANT SELECT ON giv.mood_tags TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.mood_tags TO giv_service;
  END IF;
END $rls$;

-- journal_prompts (Phase 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.journal_prompts') IS NOT NULL THEN
    ALTER TABLE giv.journal_prompts ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS journal_prompts_p1 ON giv.journal_prompts;
    CREATE POLICY journal_prompts_p1 ON giv.journal_prompts FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS journal_prompts_p2 ON giv.journal_prompts;
    CREATE POLICY journal_prompts_p2 ON giv.journal_prompts FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.journal_prompts FROM giv_app, giv_service;
    GRANT SELECT ON giv.journal_prompts TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.journal_prompts TO giv_service;
  END IF;
END $rls$;

-- journal_entries (Phase 2): Only the author. Not the Care Circle, not staff. The service role can delete (account deletion) and can read an entry only when the author marked it as shared with Sam.
DO $rls$ BEGIN
  IF to_regclass('giv.journal_entries') IS NOT NULL THEN
    ALTER TABLE giv.journal_entries ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.journal_entries FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS journal_entries_p1 ON giv.journal_entries;
    CREATE POLICY journal_entries_p1 ON giv.journal_entries FOR ALL TO giv_app USING (author_user_id = giv.current_user_id()) WITH CHECK (author_user_id = giv.current_user_id());
    DROP POLICY IF EXISTS journal_entries_p2 ON giv.journal_entries;
    CREATE POLICY journal_entries_p2 ON giv.journal_entries FOR SELECT TO giv_service USING (shared_with_sam);
    DROP POLICY IF EXISTS journal_entries_p3 ON giv.journal_entries;
    CREATE POLICY journal_entries_p3 ON giv.journal_entries FOR DELETE TO giv_service USING (true);
    REVOKE ALL ON giv.journal_entries FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.journal_entries TO giv_app;
    GRANT SELECT, DELETE ON giv.journal_entries TO giv_service;
  END IF;
END $rls$;

-- content_partners (Phase 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.content_partners') IS NOT NULL THEN
    ALTER TABLE giv.content_partners ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS content_partners_p1 ON giv.content_partners;
    CREATE POLICY content_partners_p1 ON giv.content_partners FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS content_partners_p2 ON giv.content_partners;
    CREATE POLICY content_partners_p2 ON giv.content_partners FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.content_partners FROM giv_app, giv_service;
    GRANT SELECT ON giv.content_partners TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.content_partners TO giv_service;
  END IF;
END $rls$;

-- me_time_activities (Phase 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.me_time_activities') IS NOT NULL THEN
    ALTER TABLE giv.me_time_activities ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS me_time_activities_p1 ON giv.me_time_activities;
    CREATE POLICY me_time_activities_p1 ON giv.me_time_activities FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS me_time_activities_p2 ON giv.me_time_activities;
    CREATE POLICY me_time_activities_p2 ON giv.me_time_activities FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.me_time_activities FROM giv_app, giv_service;
    GRANT SELECT ON giv.me_time_activities TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.me_time_activities TO giv_service;
  END IF;
END $rls$;

-- me_time_sessions (Phase 2): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.me_time_sessions') IS NOT NULL THEN
    ALTER TABLE giv.me_time_sessions ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.me_time_sessions FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS me_time_sessions_p1 ON giv.me_time_sessions;
    CREATE POLICY me_time_sessions_p1 ON giv.me_time_sessions FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS me_time_sessions_p2 ON giv.me_time_sessions;
    CREATE POLICY me_time_sessions_p2 ON giv.me_time_sessions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.me_time_sessions FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.me_time_sessions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.me_time_sessions TO giv_service;
  END IF;
END $rls$;

-- article_topics (Phase 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.article_topics') IS NOT NULL THEN
    ALTER TABLE giv.article_topics ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS article_topics_p1 ON giv.article_topics;
    CREATE POLICY article_topics_p1 ON giv.article_topics FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS article_topics_p2 ON giv.article_topics;
    CREATE POLICY article_topics_p2 ON giv.article_topics FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.article_topics FROM giv_app, giv_service;
    GRANT SELECT ON giv.article_topics TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.article_topics TO giv_service;
  END IF;
END $rls$;

-- articles (Phase 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.articles') IS NOT NULL THEN
    ALTER TABLE giv.articles ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS articles_p1 ON giv.articles;
    CREATE POLICY articles_p1 ON giv.articles FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS articles_p2 ON giv.articles;
    CREATE POLICY articles_p2 ON giv.articles FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.articles FROM giv_app, giv_service;
    GRANT SELECT ON giv.articles TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.articles TO giv_service;
  END IF;
END $rls$;

-- article_bookmarks (Phase 2): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.article_bookmarks') IS NOT NULL THEN
    ALTER TABLE giv.article_bookmarks ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.article_bookmarks FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS article_bookmarks_p1 ON giv.article_bookmarks;
    CREATE POLICY article_bookmarks_p1 ON giv.article_bookmarks FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS article_bookmarks_p2 ON giv.article_bookmarks;
    CREATE POLICY article_bookmarks_p2 ON giv.article_bookmarks FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.article_bookmarks FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.article_bookmarks TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.article_bookmarks TO giv_service;
  END IF;
END $rls$;

-- content_condition_tags (Phase 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.content_condition_tags') IS NOT NULL THEN
    ALTER TABLE giv.content_condition_tags ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS content_condition_tags_p1 ON giv.content_condition_tags;
    CREATE POLICY content_condition_tags_p1 ON giv.content_condition_tags FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS content_condition_tags_p2 ON giv.content_condition_tags;
    CREATE POLICY content_condition_tags_p2 ON giv.content_condition_tags FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.content_condition_tags FROM giv_app, giv_service;
    GRANT SELECT ON giv.content_condition_tags TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.content_condition_tags TO giv_service;
  END IF;
END $rls$;

-- community_spaces (Phase 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.community_spaces') IS NOT NULL THEN
    ALTER TABLE giv.community_spaces ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS community_spaces_p1 ON giv.community_spaces;
    CREATE POLICY community_spaces_p1 ON giv.community_spaces FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS community_spaces_p2 ON giv.community_spaces;
    CREATE POLICY community_spaces_p2 ON giv.community_spaces FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.community_spaces FROM giv_app, giv_service;
    GRANT SELECT ON giv.community_spaces TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.community_spaces TO giv_service;
  END IF;
END $rls$;

-- community_memberships (Phase 2): Only the user it belongs to (user_id = signed-in user).
DO $rls$ BEGIN
  IF to_regclass('giv.community_memberships') IS NOT NULL THEN
    ALTER TABLE giv.community_memberships ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.community_memberships FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS community_memberships_p1 ON giv.community_memberships;
    CREATE POLICY community_memberships_p1 ON giv.community_memberships FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS community_memberships_p2 ON giv.community_memberships;
    CREATE POLICY community_memberships_p2 ON giv.community_memberships FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.community_memberships FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.community_memberships TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.community_memberships TO giv_service;
  END IF;
END $rls$;

-- community_posts (Phase 2): The app reads the base table only for the author's own posts; everyone else reads the feed view. Authors must have joined the space.
DO $rls$ BEGIN
  IF to_regclass('giv.community_posts') IS NOT NULL THEN
    ALTER TABLE giv.community_posts ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.community_posts FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS community_posts_p1 ON giv.community_posts;
    CREATE POLICY community_posts_p1 ON giv.community_posts FOR SELECT TO giv_app USING (author_user_id = giv.current_user_id());
    DROP POLICY IF EXISTS community_posts_p2 ON giv.community_posts;
    CREATE POLICY community_posts_p2 ON giv.community_posts FOR INSERT TO giv_app WITH CHECK (author_user_id = giv.current_user_id() AND EXISTS (SELECT 1 FROM giv.community_memberships cm WHERE cm.space_id = community_posts.space_id AND cm.user_id = giv.current_user_id() AND cm.left_at IS NULL));
    DROP POLICY IF EXISTS community_posts_p3 ON giv.community_posts;
    CREATE POLICY community_posts_p3 ON giv.community_posts FOR UPDATE TO giv_app USING (author_user_id = giv.current_user_id()) WITH CHECK (author_user_id = giv.current_user_id());
    DROP POLICY IF EXISTS community_posts_p4 ON giv.community_posts;
    CREATE POLICY community_posts_p4 ON giv.community_posts FOR SELECT TO giv_migrator USING (true);
    DROP POLICY IF EXISTS community_posts_p5 ON giv.community_posts;
    CREATE POLICY community_posts_p5 ON giv.community_posts FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.community_posts FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.community_posts TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.community_posts TO giv_service;
  END IF;
END $rls$;

-- community_comments (Phase 2): Same as posts.
DO $rls$ BEGIN
  IF to_regclass('giv.community_comments') IS NOT NULL THEN
    ALTER TABLE giv.community_comments ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.community_comments FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS community_comments_p1 ON giv.community_comments;
    CREATE POLICY community_comments_p1 ON giv.community_comments FOR SELECT TO giv_app USING (author_user_id = giv.current_user_id());
    DROP POLICY IF EXISTS community_comments_p2 ON giv.community_comments;
    CREATE POLICY community_comments_p2 ON giv.community_comments FOR INSERT TO giv_app WITH CHECK (author_user_id = giv.current_user_id());
    DROP POLICY IF EXISTS community_comments_p3 ON giv.community_comments;
    CREATE POLICY community_comments_p3 ON giv.community_comments FOR UPDATE TO giv_app USING (author_user_id = giv.current_user_id()) WITH CHECK (author_user_id = giv.current_user_id());
    DROP POLICY IF EXISTS community_comments_p4 ON giv.community_comments;
    CREATE POLICY community_comments_p4 ON giv.community_comments FOR SELECT TO giv_migrator USING (true);
    DROP POLICY IF EXISTS community_comments_p5 ON giv.community_comments;
    CREATE POLICY community_comments_p5 ON giv.community_comments FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.community_comments FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.community_comments TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.community_comments TO giv_service;
  END IF;
END $rls$;

-- community_reactions (Phase 2): Everyone signed in can see reactions; each user adds or removes only their own.
DO $rls$ BEGIN
  IF to_regclass('giv.community_reactions') IS NOT NULL THEN
    ALTER TABLE giv.community_reactions ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.community_reactions FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS community_reactions_p1 ON giv.community_reactions;
    CREATE POLICY community_reactions_p1 ON giv.community_reactions FOR SELECT TO giv_app USING (giv.current_user_id() IS NOT NULL);
    DROP POLICY IF EXISTS community_reactions_p2 ON giv.community_reactions;
    CREATE POLICY community_reactions_p2 ON giv.community_reactions FOR INSERT TO giv_app WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS community_reactions_p3 ON giv.community_reactions;
    CREATE POLICY community_reactions_p3 ON giv.community_reactions FOR DELETE TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS community_reactions_p4 ON giv.community_reactions;
    CREATE POLICY community_reactions_p4 ON giv.community_reactions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.community_reactions FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT ON giv.community_reactions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.community_reactions TO giv_service;
  END IF;
END $rls$;

-- community_reports (Phase 2): The reporter sees and creates their own reports; moderators work through the service.
DO $rls$ BEGIN
  IF to_regclass('giv.community_reports') IS NOT NULL THEN
    ALTER TABLE giv.community_reports ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.community_reports FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS community_reports_p1 ON giv.community_reports;
    CREATE POLICY community_reports_p1 ON giv.community_reports FOR SELECT TO giv_app USING (reporter_user_id = giv.current_user_id());
    DROP POLICY IF EXISTS community_reports_p2 ON giv.community_reports;
    CREATE POLICY community_reports_p2 ON giv.community_reports FOR INSERT TO giv_app WITH CHECK (reporter_user_id = giv.current_user_id());
    DROP POLICY IF EXISTS community_reports_p3 ON giv.community_reports;
    CREATE POLICY community_reports_p3 ON giv.community_reports FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.community_reports FROM giv_app, giv_service;
    GRANT INSERT, SELECT ON giv.community_reports TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.community_reports TO giv_service;
  END IF;
END $rls$;

-- community_blocks (Phase 2): Only the user who blocked.
DO $rls$ BEGIN
  IF to_regclass('giv.community_blocks') IS NOT NULL THEN
    ALTER TABLE giv.community_blocks ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.community_blocks FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS community_blocks_p1 ON giv.community_blocks;
    CREATE POLICY community_blocks_p1 ON giv.community_blocks FOR ALL TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS community_blocks_p2 ON giv.community_blocks;
    CREATE POLICY community_blocks_p2 ON giv.community_blocks FOR SELECT TO giv_migrator USING (true);
    DROP POLICY IF EXISTS community_blocks_p3 ON giv.community_blocks;
    CREATE POLICY community_blocks_p3 ON giv.community_blocks FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.community_blocks FROM giv_app, giv_service;
    GRANT DELETE, INSERT, SELECT, UPDATE ON giv.community_blocks TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.community_blocks TO giv_service;
  END IF;
END $rls$;

-- highlights (Phase 2): Only the user it belongs to (user_id = signed-in user); read-only for the app, written by the service.
DO $rls$ BEGIN
  IF to_regclass('giv.highlights') IS NOT NULL THEN
    ALTER TABLE giv.highlights ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.highlights FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS highlights_p1 ON giv.highlights;
    CREATE POLICY highlights_p1 ON giv.highlights FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS highlights_p2 ON giv.highlights;
    CREATE POLICY highlights_p2 ON giv.highlights FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.highlights FROM giv_app, giv_service;
    GRANT SELECT ON giv.highlights TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.highlights TO giv_service;
  END IF;
END $rls$;

-- highlight_sources (Phase 2): Only the user it belongs to (user_id = signed-in user); read-only for the app, written by the service.
DO $rls$ BEGIN
  IF to_regclass('giv.highlight_sources') IS NOT NULL THEN
    ALTER TABLE giv.highlight_sources ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.highlight_sources FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS highlight_sources_p1 ON giv.highlight_sources;
    CREATE POLICY highlight_sources_p1 ON giv.highlight_sources FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS highlight_sources_p2 ON giv.highlight_sources;
    CREATE POLICY highlight_sources_p2 ON giv.highlight_sources FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.highlight_sources FROM giv_app, giv_service;
    GRANT SELECT ON giv.highlight_sources TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.highlight_sources TO giv_service;
  END IF;
END $rls$;

-- suggestions (Phase 2): Only the user they are for; the user can accept or dismiss.
DO $rls$ BEGIN
  IF to_regclass('giv.suggestions') IS NOT NULL THEN
    ALTER TABLE giv.suggestions ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.suggestions FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS suggestions_p1 ON giv.suggestions;
    CREATE POLICY suggestions_p1 ON giv.suggestions FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS suggestions_p2 ON giv.suggestions;
    CREATE POLICY suggestions_p2 ON giv.suggestions FOR UPDATE TO giv_app USING (user_id = giv.current_user_id()) WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS suggestions_p3 ON giv.suggestions;
    CREATE POLICY suggestions_p3 ON giv.suggestions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.suggestions FROM giv_app, giv_service;
    GRANT SELECT, UPDATE ON giv.suggestions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.suggestions TO giv_service;
  END IF;
END $rls$;

-- metric_definitions (Phase 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.metric_definitions') IS NOT NULL THEN
    ALTER TABLE giv.metric_definitions ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS metric_definitions_p1 ON giv.metric_definitions;
    CREATE POLICY metric_definitions_p1 ON giv.metric_definitions FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS metric_definitions_p2 ON giv.metric_definitions;
    CREATE POLICY metric_definitions_p2 ON giv.metric_definitions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.metric_definitions FROM giv_app, giv_service;
    GRANT SELECT ON giv.metric_definitions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.metric_definitions TO giv_service;
  END IF;
END $rls$;

-- device_providers (Phase 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.device_providers') IS NOT NULL THEN
    ALTER TABLE giv.device_providers ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS device_providers_p1 ON giv.device_providers;
    CREATE POLICY device_providers_p1 ON giv.device_providers FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS device_providers_p2 ON giv.device_providers;
    CREATE POLICY device_providers_p2 ON giv.device_providers FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.device_providers FROM giv_app, giv_service;
    GRANT SELECT ON giv.device_providers TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.device_providers TO giv_service;
  END IF;
END $rls$;

-- device_connections (Phase 2): Care Circle members with "health.view" read; members with "health.manage_devices" write.
DO $rls$ BEGIN
  IF to_regclass('giv.device_connections') IS NOT NULL THEN
    ALTER TABLE giv.device_connections ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.device_connections FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS device_connections_p1 ON giv.device_connections;
    CREATE POLICY device_connections_p1 ON giv.device_connections FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'health.view'));
    DROP POLICY IF EXISTS device_connections_p2 ON giv.device_connections;
    CREATE POLICY device_connections_p2 ON giv.device_connections FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'health.manage_devices'));
    DROP POLICY IF EXISTS device_connections_p3 ON giv.device_connections;
    CREATE POLICY device_connections_p3 ON giv.device_connections FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'health.manage_devices')) WITH CHECK (giv.has_circle_permission(circle_id, 'health.manage_devices'));
    DROP POLICY IF EXISTS device_connections_p4 ON giv.device_connections;
    CREATE POLICY device_connections_p4 ON giv.device_connections FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.device_connections FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.device_connections TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.device_connections TO giv_service;
  END IF;
END $rls$;

-- health_readings (Phase 2): Members with "view health" read; members with "manage devices" may add manual readings; device data is written by the service.
DO $rls$ BEGIN
  IF to_regclass('giv.health_readings') IS NOT NULL THEN
    ALTER TABLE giv.health_readings ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.health_readings FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS health_readings_p1 ON giv.health_readings;
    CREATE POLICY health_readings_p1 ON giv.health_readings FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'health.view'));
    DROP POLICY IF EXISTS health_readings_p2 ON giv.health_readings;
    CREATE POLICY health_readings_p2 ON giv.health_readings FOR INSERT TO giv_app WITH CHECK (source = 'manual' AND entered_by = giv.current_user_id() AND giv.has_circle_permission(circle_id, 'health.manage_devices'));
    DROP POLICY IF EXISTS health_readings_p3 ON giv.health_readings;
    CREATE POLICY health_readings_p3 ON giv.health_readings FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.health_readings FROM giv_app, giv_service;
    GRANT INSERT, SELECT ON giv.health_readings TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.health_readings TO giv_service;
  END IF;
END $rls$;

-- health_daily_summaries (Phase 2): Members with "view health" read; written by the service.
DO $rls$ BEGIN
  IF to_regclass('giv.health_daily_summaries') IS NOT NULL THEN
    ALTER TABLE giv.health_daily_summaries ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.health_daily_summaries FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS health_daily_summaries_p1 ON giv.health_daily_summaries;
    CREATE POLICY health_daily_summaries_p1 ON giv.health_daily_summaries FOR SELECT TO giv_app USING (giv.has_circle_permission(circle_id, 'health.view'));
    DROP POLICY IF EXISTS health_daily_summaries_p2 ON giv.health_daily_summaries;
    CREATE POLICY health_daily_summaries_p2 ON giv.health_daily_summaries FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.health_daily_summaries FROM giv_app, giv_service;
    GRANT SELECT ON giv.health_daily_summaries TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.health_daily_summaries TO giv_service;
  END IF;
END $rls$;

-- clinician_shares (Phase 2): Members with "view health" and the clinician concerned see it; members with "share health" create or revoke it.
DO $rls$ BEGIN
  IF to_regclass('giv.clinician_shares') IS NOT NULL THEN
    ALTER TABLE giv.clinician_shares ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.clinician_shares FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS clinician_shares_p1 ON giv.clinician_shares;
    CREATE POLICY clinician_shares_p1 ON giv.clinician_shares FOR SELECT TO giv_app USING (clinician_user_id = giv.current_user_id() OR giv.has_circle_permission(circle_id, 'health.view'));
    DROP POLICY IF EXISTS clinician_shares_p2 ON giv.clinician_shares;
    CREATE POLICY clinician_shares_p2 ON giv.clinician_shares FOR INSERT TO giv_app WITH CHECK (giv.has_circle_permission(circle_id, 'health.share'));
    DROP POLICY IF EXISTS clinician_shares_p3 ON giv.clinician_shares;
    CREATE POLICY clinician_shares_p3 ON giv.clinician_shares FOR UPDATE TO giv_app USING (giv.has_circle_permission(circle_id, 'health.share')) WITH CHECK (giv.has_circle_permission(circle_id, 'health.share'));
    DROP POLICY IF EXISTS clinician_shares_p4 ON giv.clinician_shares;
    CREATE POLICY clinician_shares_p4 ON giv.clinician_shares FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.clinician_shares FROM giv_app, giv_service;
    GRANT INSERT, SELECT, UPDATE ON giv.clinician_shares TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.clinician_shares TO giv_service;
  END IF;
END $rls$;

-- staff_users (Phase 2): No access for the app role. Only the service role (workers, staff tools).
DO $rls$ BEGIN
  IF to_regclass('giv.staff_users') IS NOT NULL THEN
    ALTER TABLE giv.staff_users ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.staff_users FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS staff_users_p1 ON giv.staff_users;
    CREATE POLICY staff_users_p1 ON giv.staff_users FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.staff_users FROM giv_app, giv_service;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.staff_users TO giv_service;
  END IF;
END $rls$;

-- support_tickets (Phase 2): A user sees and creates their own tickets; staff work through the service.
DO $rls$ BEGIN
  IF to_regclass('giv.support_tickets') IS NOT NULL THEN
    ALTER TABLE giv.support_tickets ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.support_tickets FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS support_tickets_p1 ON giv.support_tickets;
    CREATE POLICY support_tickets_p1 ON giv.support_tickets FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS support_tickets_p2 ON giv.support_tickets;
    CREATE POLICY support_tickets_p2 ON giv.support_tickets FOR INSERT TO giv_app WITH CHECK (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS support_tickets_p3 ON giv.support_tickets;
    CREATE POLICY support_tickets_p3 ON giv.support_tickets FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.support_tickets FROM giv_app, giv_service;
    GRANT INSERT, SELECT ON giv.support_tickets TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.support_tickets TO giv_service;
  END IF;
END $rls$;

-- support_ticket_events (Phase 2): No access for the app role. Only the service role (workers, staff tools).
DO $rls$ BEGIN
  IF to_regclass('giv.support_ticket_events') IS NOT NULL THEN
    ALTER TABLE giv.support_ticket_events ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.support_ticket_events FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS support_ticket_events_p1 ON giv.support_ticket_events;
    CREATE POLICY support_ticket_events_p1 ON giv.support_ticket_events FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.support_ticket_events FROM giv_app, giv_service;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.support_ticket_events TO giv_service;
  END IF;
END $rls$;

-- content_revisions (Phase 2): No access for the app role. Only the service role (workers, staff tools).
DO $rls$ BEGIN
  IF to_regclass('giv.content_revisions') IS NOT NULL THEN
    ALTER TABLE giv.content_revisions ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS content_revisions_p1 ON giv.content_revisions;
    CREATE POLICY content_revisions_p1 ON giv.content_revisions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.content_revisions FROM giv_app, giv_service;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.content_revisions TO giv_service;
  END IF;
END $rls$;

-- moderation_actions (Phase 2): No access for the app role. Only the service role (workers, staff tools).
DO $rls$ BEGIN
  IF to_regclass('giv.moderation_actions') IS NOT NULL THEN
    ALTER TABLE giv.moderation_actions ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.moderation_actions FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS moderation_actions_p1 ON giv.moderation_actions;
    CREATE POLICY moderation_actions_p1 ON giv.moderation_actions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.moderation_actions FROM giv_app, giv_service;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.moderation_actions TO giv_service;
  END IF;
END $rls$;

-- subscription_plans (Phase 2): Reference data: every signed-in user can read; only migrations and the service write.
DO $rls$ BEGIN
  IF to_regclass('giv.subscription_plans') IS NOT NULL THEN
    ALTER TABLE giv.subscription_plans ENABLE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS subscription_plans_p1 ON giv.subscription_plans;
    CREATE POLICY subscription_plans_p1 ON giv.subscription_plans FOR SELECT TO giv_app USING (true);
    DROP POLICY IF EXISTS subscription_plans_p2 ON giv.subscription_plans;
    CREATE POLICY subscription_plans_p2 ON giv.subscription_plans FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.subscription_plans FROM giv_app, giv_service;
    GRANT SELECT ON giv.subscription_plans TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.subscription_plans TO giv_service;
  END IF;
END $rls$;

-- subscriptions (Phase 2): Only the user it belongs to (user_id = signed-in user); read-only for the app, written by the service.
DO $rls$ BEGIN
  IF to_regclass('giv.subscriptions') IS NOT NULL THEN
    ALTER TABLE giv.subscriptions ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.subscriptions FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS subscriptions_p1 ON giv.subscriptions;
    CREATE POLICY subscriptions_p1 ON giv.subscriptions FOR SELECT TO giv_app USING (user_id = giv.current_user_id());
    DROP POLICY IF EXISTS subscriptions_p2 ON giv.subscriptions;
    CREATE POLICY subscriptions_p2 ON giv.subscriptions FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.subscriptions FROM giv_app, giv_service;
    GRANT SELECT ON giv.subscriptions TO giv_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.subscriptions TO giv_service;
  END IF;
END $rls$;

-- subscription_events (Phase 2): No access for the app role. Only the service role (workers, staff tools).
DO $rls$ BEGIN
  IF to_regclass('giv.subscription_events') IS NOT NULL THEN
    ALTER TABLE giv.subscription_events ENABLE ROW LEVEL SECURITY;
    ALTER TABLE giv.subscription_events FORCE ROW LEVEL SECURITY;
    DROP POLICY IF EXISTS subscription_events_p1 ON giv.subscription_events;
    CREATE POLICY subscription_events_p1 ON giv.subscription_events FOR ALL TO giv_service USING (true) WITH CHECK (true);
    REVOKE ALL ON giv.subscription_events FROM giv_app, giv_service;
    GRANT SELECT, INSERT, UPDATE, DELETE ON giv.subscription_events TO giv_service;
  END IF;
END $rls$;

-- Community read models (Phase 2).
DO $rls$ BEGIN
  IF to_regclass('giv.community_feed') IS NOT NULL THEN
    GRANT SELECT ON giv.community_feed, giv.community_comment_feed TO giv_app, giv_service;
  END IF;
END $rls$;

GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA giv TO giv_app, giv_service;
REVOKE EXECUTE ON FUNCTION giv.attach_standard_triggers(text, boolean) FROM giv_app, giv_service, PUBLIC;
REVOKE EXECUTE ON FUNCTION giv.ensure_month_partition(regclass, date) FROM giv_app, PUBLIC;
