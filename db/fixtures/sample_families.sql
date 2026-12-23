-- Made-up sample families for local runs and tests. Every person and address is invented;
-- addresses use the reserved example.test domain. Never put real people's data here.
-- Loaded as the superuser after db/schema (tools/dbload.py). The ids are fixed and repeated
-- in tests/support/families.py.
--
-- Family A: two caregivers share one circle. Family B: one caregiver.
-- The outsider has an account and no circle: tests use it to prove that row-level
-- security shows nothing across families.

INSERT INTO giv.users (id, email, email_verified, display_name, given_name, family_name, time_zone, locale, onboarding_completed_at) VALUES
  ('10000000-0000-4000-8000-000000000001', 'carer.a1@example.test', true, 'Sample Carer A1', 'Sample', 'Carer A1', 'Europe/London',    'en-GB', now()),
  ('10000000-0000-4000-8000-000000000002', 'carer.a2@example.test', true, 'Sample Carer A2', 'Sample', 'Carer A2', 'America/New_York', 'en-US', now()),
  ('20000000-0000-4000-8000-000000000001', 'carer.b1@example.test', true, 'Sample Carer B1', 'Sample', 'Carer B1', 'America/Chicago',  'en-US', now()),
  ('90000000-0000-4000-8000-000000000001', 'outsider@example.test', true, 'Sample Outsider', 'Sample', 'Outsider', 'UTC',              'en-US', now());

INSERT INTO giv.user_identities (user_id, issuer, tenant_id, object_id, subject) VALUES
  ('10000000-0000-4000-8000-000000000001', 'https://stand-in.giv.test/v2.0', 'stand-in-tenant', 'oid-a1',       'sub-oid-a1'),
  ('10000000-0000-4000-8000-000000000002', 'https://stand-in.giv.test/v2.0', 'stand-in-tenant', 'oid-a2',       'sub-oid-a2'),
  ('20000000-0000-4000-8000-000000000001', 'https://stand-in.giv.test/v2.0', 'stand-in-tenant', 'oid-b1',       'sub-oid-b1'),
  ('90000000-0000-4000-8000-000000000001', 'https://stand-in.giv.test/v2.0', 'stand-in-tenant', 'oid-outsider', 'sub-oid-outsider');

INSERT INTO giv.care_recipients (id, display_name, preferred_name, time_zone, created_by) VALUES
  ('30000000-0000-4000-8000-000000000001', 'Sample Person A', 'Person A', 'Europe/London',   '10000000-0000-4000-8000-000000000001'),
  ('30000000-0000-4000-8000-000000000002', 'Sample Person B', NULL,       'America/Chicago', '20000000-0000-4000-8000-000000000001');

INSERT INTO giv.care_circles (id, care_recipient_id, name, created_by) VALUES
  ('40000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', 'Sample Person A''s Care Circle', '10000000-0000-4000-8000-000000000001'),
  ('40000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000002', 'Sample Person B''s Care Circle', '20000000-0000-4000-8000-000000000001');

INSERT INTO giv.circle_memberships (id, circle_id, user_id, role_code, invited_by, created_by) VALUES
  ('50000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', 'primary_caregiver',   NULL,                                   '10000000-0000-4000-8000-000000000001'),
  ('50000000-0000-4000-8000-000000000002', '40000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002', 'secondary_caregiver', '10000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001'),
  ('50000000-0000-4000-8000-000000000003', '40000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', 'primary_caregiver',   NULL,                                   '20000000-0000-4000-8000-000000000001');

-- One condition per person cared for: health data the outsider must never see.
INSERT INTO giv.care_recipient_conditions (care_recipient_id, condition_id, circle_id, created_by)
SELECT '30000000-0000-4000-8000-000000000001', c.id, '40000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001'
  FROM giv.conditions AS c WHERE c.code = 'chronic_illness';
INSERT INTO giv.care_recipient_conditions (care_recipient_id, condition_id, circle_id, created_by)
SELECT '30000000-0000-4000-8000-000000000002', c.id, '40000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001'
  FROM giv.conditions AS c WHERE c.code = 'age_related_decline';

INSERT INTO giv.user_settings (user_id, default_circle_id) VALUES
  ('10000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002', '40000000-0000-4000-8000-000000000001'),
  ('20000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000002'),
  ('90000000-0000-4000-8000-000000000001', NULL);
