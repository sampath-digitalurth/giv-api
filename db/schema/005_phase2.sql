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
