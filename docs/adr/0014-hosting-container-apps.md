---
id: ADR-0014
title: Azure Container Apps, one image with three entry points
status: Proposed
date: 2026-12-23
---

# ADR-0014: Azure Container Apps, one image with three entry points

## Context and problem

The API, the relay and the scheduled jobs share all their code. They need somewhere to run that the team can operate without much platform work. The stack sheet plans Azure Container Apps.

## Decision drivers

- One build and one image for all three kinds of work.
- Managed scaling, revisions and secrets.
- Little to operate for a small team.

## Considered options

1. Azure Container Apps: the API and the relay as container apps, the scheduled jobs as Container Apps jobs, all from one image.
2. Azure App Service for the API, with WebJobs or Functions for background work.
3. Azure Kubernetes Service.

## Decision outcome

Chosen: option 1, until open question 6 is answered.

- One image, built from `deploy/Dockerfile`, with three entry points: `giv-api`, `giv-worker` and `giv-job <name>`.
- The API runs with HTTPS ingress and at least one replica in production.
- The relay runs with no ingress and exactly the replicas it needs; it must never scale to zero while mail is waiting.
- Each scheduled job runs as a Container Apps job with a cron trigger, from the job registry.
- `deploy/compose.yaml` runs PostgreSQL 16 with pgvector for local use.

Option 2 splits background work onto a different model. Option 3 is more platform than a small team needs.

## Consequences

Good:

- One build, one image scan, one version for everything.
- Revisions make rollback a traffic switch.

Bad:

- Azure-specific deployment files; the code itself stays portable.
- Scaling rules and job behaviour are unchecked until the first deployment.

## Confirmation

- Review item: deployment files under `deploy/azure/` keep the three entry points and the one image.

## More information

- Open question 6: is Azure Container Apps confirmed for the API, the worker and scheduled jobs? Default: yes, one image with three entry points.
- Runbooks: [deploy.md](../runbooks/deploy.md) and [rollback.md](../runbooks/rollback.md).
