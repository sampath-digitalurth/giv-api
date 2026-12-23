-- Proposal 0002 · draft 23 Dec 2026 · not yet run on a database.
-- Let the audit partition job run with the service key.
--
-- Why: giv.ensure_month_partition() runs with its caller's rights. giv_service has only
-- USAGE on schema giv, so the monthly job (giv-job audit_partitions) cannot create the
-- next month's audit_log partition. Without that partition, rows pile up in
-- audit_log_default, and a month's partition can no longer be added once rows for that
-- month sit there.
--
-- Change: run the function with its owner's rights (giv_migrator owns the schema and
-- audit_log), fix its search path, and let only giv_service call it.
-- Run as giv_migrator, after 001_sprint1.sql.
--
-- rls_policies.sql already grants EXECUTE on this function to giv_service only (its last
-- three lines). The REVOKE and GRANT below repeat that, so the function is never callable
-- with the owner's rights by giv_app, whatever order the files run in.

ALTER FUNCTION giv.ensure_month_partition(regclass, date) SECURITY DEFINER;
ALTER FUNCTION giv.ensure_month_partition(regclass, date) SET search_path = giv, pg_temp;
REVOKE EXECUTE ON FUNCTION giv.ensure_month_partition(regclass, date) FROM PUBLIC, giv_app;
GRANT EXECUTE ON FUNCTION giv.ensure_month_partition(regclass, date) TO giv_service;
