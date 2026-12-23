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
