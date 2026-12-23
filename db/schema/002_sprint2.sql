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
