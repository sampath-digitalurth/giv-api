---
name: release-notes
description: Build the CHANGELOG.md section for a release from the notes in changes/, and check the runbooks. Use when preparing a release.
argument-hint: "<version>"
---

# Build the release notes

Release: $ARGUMENTS. If the version or date is unknown, ask the API lead.

1. Read `docs/agents/release-notes.md` and follow it step by step, in order.
2. Keep health data, names, emails and secrets out of every line.
3. Open the pull request and stop there. A person merges and tags the release.
