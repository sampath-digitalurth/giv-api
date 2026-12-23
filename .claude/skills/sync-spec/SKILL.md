---
name: sync-spec
description: Bring the specs for one requirement document prefix, such as ONB, in line with a reissued document version. Use when a requirement document gets a new version or the spec-version check lists stale specs.
argument-hint: "<prefix>"
---

# Sync specs with a reissued document

Prefix to sync: $ARGUMENTS. If no prefix was given, ask for one.

1. Read `docs/agents/sync-spec.md` and follow it step by step, in order.
2. Keep every ID: change text under old IDs, add new ones as the document numbers them, and mark withdrawn ones instead of deleting them.
3. When a step cannot be done, or the new document cannot be read, stop and ask. Never weaken a check to get past a step.
