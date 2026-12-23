# Glossary

What each word means in this repository. When a spec first uses a new term, add it here in the same pull request.

| Term | Meaning here |
|---|---|
| A1 to A11, C2 to C8, R1 to R6 | Labels from the first-slice data model: A for API rules, C for table changes, R for changes to the database's access rules |
| Acceptance criterion | A testable statement in a requirement document, with an ID such as AC-CIR-04.1 |
| ADR | Architecture decision record: one short file per decision, saying what was chosen and why. See docs/adr/ |
| App key, service key | The two database logins. The app key (giv_app) serves a signed-in user under row-level security. The service key (giv_service) serves background work and the named purposes only |
| app.user_id | The setting each transaction sets first, so the database knows who is asking. It is set transaction-local, so it never leaks to the next user of a pooled connection |
| Breaking change | A change to the API contract that would stop an app version already on phones from working |
| Contract | contracts/openapi.json: the description of every call. The mobile lanes build against it |
| Dedupe key | A unique key on each outbox row, so the same message is never queued twice |
| ETag, If-Match | ETag is the version stamp a read returns, taken from updated_at. If-Match is the stamp an edit sends back. A different stamp means someone changed the row first, so the edit gets 412; an edit with no stamp gets 428 |
| Gate | A CI check that must pass before a pull request can merge |
| Hook | A script Claude Code runs at a set moment, such as after each edit or before it stops |
| Module | One folder of code per requirement area, such as circles |
| Outbox | A table of messages to send, written in the same transaction as the change that causes them |
| PHI | Protected health information. The team's README treats all health data as PHI |
| PHI marker (x-phi) | A flag in a route's contract entry saying the call shows health data. Every such call writes a read row to the audit log |
| Playbook | The steps for one kind of change, in docs/agents/ |
| Pre-commit | Checks that run on a developer's machine before each commit |
| Problem details (RFC 9457) | The one shape of every error body: type, title, status, detail and our code, sent as application/problem+json |
| Relay | The worker loop that claims outbox rows, sends them and records each attempt |
| Repeat-safe | A call that gives the same result when the phone sends it twice; also called idempotent |
| Row-level security | Database rules that decide which rows each user can see and change |
| Service purpose | A named reason to use the service key, such as identity_lookup at sign-in. The full list is in docs/architecture/data-access.md |
| Skill | A packaged set of steps Claude Code loads when a task needs it, or on /name |
| SKIP LOCKED | A PostgreSQL option that lets several workers claim different rows without waiting for one another |
| Spec folder | spec.md, design.md and tasks.md for one sub-feature, in docs/specs/ |
| Stand-in issuer | A local maker of sign-in tokens, for developer machines and tests only. Start-up refuses to run it anywhere else |
| Subagent | A Claude Code helper with its own instructions and limited tools; here, the read-only reviewers |
| Traceability | The link from each requirement and criterion to the tests and code that meet it |
| Traceability tag (pytest.mark.req) | The marker that ties a test to a criterion, for example @pytest.mark.req("AC-HOME-06.1") |
