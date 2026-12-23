---
name: sync-schema
description: Take a new version of the team's database scripts into db/schema and update models, enums and repositories, or propose a schema change to the database owner. Use when the database owner issues new SQL, or when a feature needs a table or column that db/schema does not hold.
argument-hint: "<folder> <version>"
---

# Sync the team's database scripts

Source and version: $ARGUMENTS. If either is missing, ask the person who asked.

1. Read `docs/agents/sync-schema.md` and follow it step by step, in order.
2. Never edit `db/schema/` by hand. A change we need goes to `db/proposed/` as a numbered script, with an issue for the database owner.
3. When a step cannot be done, or the new SQL drops or renames something the code uses, stop and ask. Never weaken a check to get past a step.
