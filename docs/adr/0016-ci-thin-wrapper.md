---
id: ADR-0016
title: CI as a thin wrapper over poe verify
status: Proposed
date: 2026-12-23
---

# ADR-0016: CI as a thin wrapper over poe verify

## Context and problem

The checks that decide whether a change may merge must be the same checks a person or an agent runs locally. Where the code is hosted, GitHub or Azure DevOps, is not settled yet.

## Decision drivers

- What passes locally passes in CI, and the other way round.
- Moving CI to another host is cheap.
- Required checks cannot be skipped.

## Considered options

1. GitHub Actions workflows that only install uv and call poe tasks.
2. CI logic written out in the workflow files.

## Decision outcome

Chosen: option 1.

- On each pull request, CI runs `uv run poe verify`, the same command anyone runs locally.
- Every night, CI runs the long fuzzing (`uv run poe test-fuzz`), a dependency audit, a link check and an image scan.
- Branch protection makes the CI checks required and stops anyone pushing to main.
- Moving to Azure Pipelines changes one workflow file, because the logic lives in poe tasks.

## Consequences

Good:

- No "works on my machine" gap between local runs and CI.
- The workflow files stay short and rarely change.

Bad:

- CI-only features, such as caching, are used sparingly to keep the wrapper thin.

## Confirmation

- Required status checks and branch protection.
- Review item: workflow files call poe tasks rather than holding logic of their own.

## More information

- Open question 1: where does the code live, its own repository or the team's, and on GitHub or Azure DevOps? Default: its own repository, on GitHub, with the team's SQL synced by script with checksums.
