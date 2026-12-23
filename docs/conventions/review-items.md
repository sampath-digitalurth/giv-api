# Review items

The rules no machine can check. Reviewers, human or subagent, look for each one. Before a pull request is opened, `/implement-feature` and `/fix-bug` run the three read-only reviewer subagents (privacy-reviewer, spec-auditor and code-reviewer); then a person reviews.

When a review item gains a machine check, move it: name the check in its convention file and remove it here.

## Rules

| Rule | Check |
|---|---|
| Code: each service function owns one transaction per use case | `Review item` |
| Code: repositories return plain records, never ORM objects or sessions | `Review item` |
| Code: every module has the same files | `Review item` |
| Code: plain, simple code, with no abstraction before a second use | `Review item` |
| API: paths start with /v1 and use nouns and plural collections | `Review item` |
| API: JSON fields are camelCase, through giv.core.web.ApiModel | `Review item` |
| API: ids in paths and bodies are UUIDs | `Review item` |
| API: reads of editable things return an ETag taken from updated_at | `Review item` |
| API: a breaking change is approved by the API lead and a mobile reviewer | `Review item` |
| API: lists page with a cursor once they can grow | `Review item` |
| API: each write's design.md says what a repeat does | `Review item` |
| Errors: module error classes subclass a type from giv.core.errors | `Review item` |
| Errors: services raise errors; routers never build error bodies | `Review item` |
| Errors: detail text never holds health data, an email address or a token | `Review item` |
| Logging: event names are snake_case and say what happened | `Review item` |
| Logging: ids and counts only, never names, email addresses or typed text | `Review item` |
| Logging: never log bodies, outbox payloads or SQL parameters | `Review item` |
| Logging: every line carries the request id, or the relay or job name | `Review item` |
| Logging: an exception is logged once, where it is handled | `Review item` |
| Privacy: email and push templates never name the person cared for or their health | `Review item` |
| Privacy: span attributes hold ids and route templates only | `Review item` |
| Privacy: the pull request states its health-data impact | `Review item` |
| Tests: the failing tests land before the code | `Review item` |
| Tests: a bug fix's test failed before the fix | `Review item` |
| Tests: database tests carry the db marker | `Review item` |
| Tests: row-level security is tested on a real database, never mocked | `Review item` |
| Tests: only made-up data | `Review item` |
| Tests: no sleeps, no order dependence | `Review item` |
| Git: branch names and Conventional Commits | `Review item` |
| Git: one spec task per pull request where possible | `Review item` |
| Git: no secrets, .env files or real data in a commit | `Review item` |
| Specs: design.md is reviewed before code is written | `Review item` |
| Database: our schema needs go to db/proposed/ as requests, never into db/schema/ | `Review item` |
| Operations: a runbook gains a line after each incident | `Review item` |
| CI: workflow files call poe tasks and hold no logic of their own | `Review item` |
| Hosting: deployment keeps one image with three entry points | `Review item` |
