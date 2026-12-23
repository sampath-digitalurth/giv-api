---
name: add-endpoint
description: Add one API call to an existing module, tests first. Use when a design names a call that does not exist yet, or when asked to add an endpoint or route.
argument-hint: "<module> <name>"
---

# Add an endpoint

Call to add: $ARGUMENTS. If the module, name or requirement ID is missing, find them in the spec's `design.md` or ask.

1. Read `docs/agents/add-endpoint.md` and follow it step by step, in order.
2. Write the tests first and see them fail before scaffolding with `uv run poe new-endpoint`.
3. When a step cannot be done, or no requirement ID fits the call, stop and ask. Never weaken a check to get past a step.
