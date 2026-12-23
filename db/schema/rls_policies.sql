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
