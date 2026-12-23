# Deploy

How a release reaches an environment. This stays generic until hosting is confirmed (open question 6). The default is Azure Container Apps, with one image and three entry points ([ADR-0014](../adr/0014-hosting-container-apps.md)). Azure steps here are unchecked.

## Before you start

- The release is merged to main, and CI is green.
- The release notes are built with `uv run poe release-notes`, and `CHANGELOG.md` is updated.
- Any new database script in the release has the database owner's approval.
- The mobile lanes know about any contract change in the release.

## Steps

1. **Build** one image from `deploy/Dockerfile`. Tag it with the release version and the commit.
2. **Scan** the image with the same scanner the nightly job uses. Stop on a critical finding.
3. **Database.** If the release needs new team scripts, the pipeline runs them as `giv_migrator`, in run order, once the database owner approves (open question 3). After Sprint 1, scripts only add, so the version still running keeps working.
4. **Worker and jobs first.** Point `giv-worker` and the scheduled jobs at the new image. They go first, so they can read anything the new API writes.
5. **API.** Deploy `giv-api` as a new revision. Move traffic to it once its health checks pass.
6. **Smoke test.**
   - The health checks answer.
   - `GET /v1/config` returns 200.
   - In a non-production environment, one test invitation reaches its test inbox.
7. **Watch** for 30 minutes in Application Insights: error rate, response times and the outbox backlog ([stuck-outbox.md](stuck-outbox.md) has the backlog query).
8. **Tag** the release, including the contract version in `contracts/openapi.json`.

## If something goes wrong

Follow [rollback.md](rollback.md). If health data may have leaked, also follow [incident.md](incident.md).
