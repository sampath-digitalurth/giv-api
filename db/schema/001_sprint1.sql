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
