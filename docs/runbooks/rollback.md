# Roll back

When a release misbehaves, go back to the last good image. Do not fix forward under pressure, unless the fix is one line and reviewed.

## Decide

- Errors rose, or a smoke test failed, since the release: roll back.
- Health data may have leaked: roll back, and follow [incident.md](incident.md) as well.

## Steps

1. **API.** Move traffic back to the previous revision (Container Apps keeps earlier revisions; unchecked).
2. **Worker and jobs.** Point them back at the previous image.
3. **Database.** There are no down scripts. Scripts only add, so the old code runs on the new schema. Never drop or alter anything by hand. If a script failed half-way, stop and call the database owner.
4. **Check.** The health checks answer, the error rate falls, and the outbox backlog drains ([stuck-outbox.md](stuck-outbox.md)).
5. **Tell** the mobile lanes, and the team, what was rolled back and why.

## Contract caution

Rolling back the API also takes away any call the release added. Before rolling back past a contract change, ask the mobile lanes which app versions already use it. If phones depend on it, prefer a fix forward, reviewed by the API lead.

## Afterwards

- Write what happened in the pull request that fixes it.
- If users were affected, add an incident note ([incidents/README.md](../incidents/README.md)).
- If this runbook missed something, add a line here.
