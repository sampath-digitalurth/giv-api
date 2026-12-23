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
