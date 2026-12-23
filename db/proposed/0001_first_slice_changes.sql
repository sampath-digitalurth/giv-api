-- giv database: proposed first-slice changes, as in the tab 'First slice: data model and delivery plan'.
-- Part 1 appends to 001_sprint1.sql. Part 2 replaces or adds lines inside rls_policies.sql.

-- ===== Part 1: append to 001_sprint1.sql =====
-- Proposed first-slice changes · draft 22 Dec 2026 · not yet run on a database.
-- Apply before 001_sprint1.sql reaches any shared database; then run rls_policies.sql.
-- IDs stay fixed: C1 and R4 are not used.

-- C2  A row's circle and person must belong together.
--     Repeat this foreign key on every later table that holds both ids.
ALTER TABLE giv.care_circles
  ADD CONSTRAINT care_circles_id_recipient_uq UNIQUE (id, care_recipient_id);
ALTER TABLE giv.care_recipient_conditions
  ADD CONSTRAINT care_recipient_conditions_pair_fk
  FOREIGN KEY (circle_id, care_recipient_id) REFERENCES giv.care_circles (id, care_recipient_id);

-- C3  One meaning of "current member"; people who left can come back; one current primary per circle.
ALTER TABLE giv.circle_memberships
  ADD CONSTRAINT circle_memberships_left_ck
  CHECK ((left_at IS NULL) = (status IN ('active', 'suspended')));
DROP INDEX giv.circle_memberships_uq;
CREATE UNIQUE INDEX circle_memberships_uq ON giv.circle_memberships (circle_id, user_id)
  WHERE left_at IS NULL AND deleted_at IS NULL;
CREATE UNIQUE INDEX circle_memberships_one_primary_uq ON giv.circle_memberships (circle_id)
  WHERE role_code = 'primary_caregiver' AND left_at IS NULL AND deleted_at IS NULL;
ALTER TABLE giv.circle_invitations
  ADD CONSTRAINT circle_invitations_not_primary_ck CHECK (role_code <> 'primary_caregiver');

-- C4  (the team decides) A skipped name stays empty and the app shows "Your loved one".
--     Leave these two lines out to store the words instead, as ONB-06.1 says.
ALTER TABLE giv.care_recipients ALTER COLUMN display_name DROP NOT NULL;
ALTER TABLE giv.care_circles    ALTER COLUMN name         DROP NOT NULL;

-- C5  No silent UTC: sign-up sends the phone's zone; the finish step copies it to the person.
ALTER TABLE giv.users           ALTER COLUMN time_zone DROP DEFAULT;
ALTER TABLE giv.care_recipients ALTER COLUMN time_zone DROP DEFAULT;

-- C6  No SQL. Keep foreign keys without delete rules: accounts are scrubbed, never deleted;
--     a purge deletes a circle's rows children first.

-- C7  One device row per install of the app, per account. The app makes install_id at first launch.
ALTER TABLE giv.user_devices ADD COLUMN install_id uuid NOT NULL;
CREATE UNIQUE INDEX user_devices_install_uq ON giv.user_devices (user_id, install_id);

-- C8  One run per user, survey and circle; a run with no circle yet also counts once.
CREATE UNIQUE INDEX survey_responses_one_run_uq
  ON giv.survey_responses (user_id, survey_definition_id, circle_id) NULLS NOT DISTINCT;

-- R1 (helpers)  The creator's own access lasts only until the circle has its first member.
CREATE OR REPLACE FUNCTION giv.can_see_recipient(p_recipient uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = giv, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM giv.care_circles c
                  WHERE c.care_recipient_id = p_recipient AND giv.is_circle_member(c.id))
      OR EXISTS (SELECT 1 FROM giv.care_recipients r
                  WHERE r.id = p_recipient AND r.user_id = giv.current_user_id())
$$;

CREATE OR REPLACE FUNCTION giv.recipient_has_members(p_recipient uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = giv, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM giv.care_circles c
                   JOIN giv.circle_memberships m ON m.circle_id = c.id
                  WHERE c.care_recipient_id = p_recipient)
$$;

-- R5  Visit stamps alone keep the version and add no audit row.
--     In giv.audit_row_change(), change the field filter to:
--       ... AND n.key NOT IN ('updated_at', 'last_seen_at', 'last_viewed_at');
--     An update that changes nothing else then writes no row, as it already does for updated_at alone.
CREATE OR REPLACE FUNCTION giv.touch_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF (to_jsonb(NEW) - 'updated_at' - 'last_seen_at' - 'last_viewed_at')
     = (to_jsonb(OLD) - 'updated_at' - 'last_seen_at' - 'last_viewed_at') THEN
    RETURN NEW;   -- only a visit stamp changed, or nothing did
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END $$;

-- R6  A member changes two columns of their own active membership, without circle.manage_members.
--     The functions run as the table's owner; Part 2 gives the owner a matching update rule (p6).
CREATE OR REPLACE FUNCTION giv.set_my_relationship(p_circle uuid, p_relationship text) RETURNS boolean
LANGUAGE sql SECURITY DEFINER SET search_path = giv, pg_temp AS $$
  WITH changed AS (
    UPDATE giv.circle_memberships
       SET relationship_to_recipient = p_relationship, updated_by = giv.current_user_id()
     WHERE circle_id = p_circle AND user_id = giv.current_user_id()
       AND status = 'active' AND deleted_at IS NULL
    RETURNING 1)
  SELECT EXISTS (SELECT 1 FROM changed)
$$;

CREATE OR REPLACE FUNCTION giv.mark_circle_viewed(p_circle uuid) RETURNS boolean
LANGUAGE sql SECURITY DEFINER SET search_path = giv, pg_temp AS $$
  WITH changed AS (
    UPDATE giv.circle_memberships
       SET last_viewed_at = now()
     WHERE circle_id = p_circle AND user_id = giv.current_user_id()
       AND status = 'active' AND deleted_at IS NULL
    RETURNING 1)
  SELECT EXISTS (SELECT 1 FROM changed)
$$;

ALTER FUNCTION giv.set_my_relationship(uuid, text) OWNER TO giv_migrator;
ALTER FUNCTION giv.mark_circle_viewed(uuid) OWNER TO giv_migrator;
REVOKE ALL ON FUNCTION giv.set_my_relationship(uuid, text), giv.mark_circle_viewed(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION giv.set_my_relationship(uuid, text), giv.mark_circle_viewed(uuid) TO giv_app;

-- ===== Part 2: edit inside rls_policies.sql =====
-- Proposed rule changes · draft 22 Dec 2026 · not yet run on a database.
-- Replace the matching CREATE POLICY and GRANT lines inside each table's block; add p6.

-- R1  care_recipients: creator access only until the first member exists (replaces p1 and p3).
CREATE POLICY care_recipients_p1 ON giv.care_recipients FOR SELECT TO giv_app
  USING (giv.can_see_recipient(id)
         OR (created_by = giv.current_user_id() AND NOT giv.recipient_has_members(id)));
CREATE POLICY care_recipients_p3 ON giv.care_recipients FOR UPDATE TO giv_app
  USING (EXISTS (SELECT 1 FROM giv.care_circles c
                  WHERE c.care_recipient_id = care_recipients.id
                    AND giv.has_circle_permission(c.id, 'circle.edit_profile'))
         OR (created_by = giv.current_user_id() AND NOT giv.recipient_has_members(id)))
  WITH CHECK (EXISTS (SELECT 1 FROM giv.care_circles c
                       WHERE c.care_recipient_id = care_recipients.id
                         AND giv.has_circle_permission(c.id, 'circle.edit_profile'))
              OR (created_by = giv.current_user_id() AND NOT giv.recipient_has_members(id)));

-- R1  care_circles: the same for the circle (replaces p1).
CREATE POLICY care_circles_p1 ON giv.care_circles FOR SELECT TO giv_app
  USING (giv.is_circle_member(id)
         OR (created_by = giv.current_user_id() AND giv.circle_has_no_members(id)));

-- R3  circle_memberships: the app key adds only the creator, as first primary (replaces p2).
--     Everyone else joins through the service key when accepting an invitation.
CREATE POLICY circle_memberships_p2 ON giv.circle_memberships FOR INSERT TO giv_app
  WITH CHECK (user_id = giv.current_user_id() AND role_code = 'primary_caregiver'
              AND EXISTS (SELECT 1 FROM giv.care_circles c
                           WHERE c.id = circle_id AND c.created_by = giv.current_user_id())
              AND giv.circle_has_no_members(circle_id));

-- R6  circle_memberships: the owner may update only the caller's own rows, so the two
--     R6 functions work under FORCE ROW LEVEL SECURITY (new p6).
DROP POLICY IF EXISTS circle_memberships_p6 ON giv.circle_memberships;
CREATE POLICY circle_memberships_p6 ON giv.circle_memberships FOR UPDATE TO giv_migrator
  USING (user_id = giv.current_user_id())
  WITH CHECK (user_id = giv.current_user_id());

-- R2  account_deletion_requests: the app may only cancel (replaces p3).
CREATE POLICY account_deletion_requests_p3 ON giv.account_deletion_requests FOR UPDATE TO giv_app
  USING (user_id = giv.current_user_id())
  WITH CHECK (user_id = giv.current_user_id() AND status = 'cancelled');

-- R2  Column grants: replace the app's table-wide UPDATE grant in each block.
--     Memberships leave out relationship_to_recipient and last_viewed_at: R6 writes those.
GRANT SELECT ON giv.users TO giv_app;
GRANT UPDATE (display_name, given_name, family_name, phone, avatar_file_id,
              time_zone, locale, last_seen_at, onboarding_completed_at) ON giv.users TO giv_app;
GRANT INSERT, SELECT ON giv.care_recipients TO giv_app;
GRANT UPDATE (display_name, preferred_name, date_of_birth, pronouns, photo_file_id,
              time_zone, notes, updated_by) ON giv.care_recipients TO giv_app;
GRANT INSERT, SELECT ON giv.care_circles TO giv_app;
GRANT UPDATE (name, updated_by) ON giv.care_circles TO giv_app;
GRANT INSERT, SELECT ON giv.circle_memberships TO giv_app;
GRANT UPDATE (role_code, status, left_at, updated_by) ON giv.circle_memberships TO giv_app;
GRANT INSERT, SELECT ON giv.consent_records TO giv_app;
GRANT UPDATE (revoked_at) ON giv.consent_records TO giv_app;
GRANT INSERT, SELECT ON giv.account_deletion_requests TO giv_app;
GRANT UPDATE (status, cancelled_at) ON giv.account_deletion_requests TO giv_app;
