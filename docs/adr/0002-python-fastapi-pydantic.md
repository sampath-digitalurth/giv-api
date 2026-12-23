---
id: ADR-0002
title: Python 3.14, FastAPI and Pydantic v2 for the API and worker
status: Accepted
date: 2026-12-23
---

# ADR-0002: Python 3.14, FastAPI and Pydantic v2 for the API and worker

## Context and problem

The brief for this repository sets the language and framework: Python with FastAPI, for both the API and the worker, in one codebase. This record fixes the version and what comes with it.

## Decision drivers

- Most calls wait on PostgreSQL, so async I/O fits.
- The mobile lanes need an exact contract, and it should come from the code, not be written by hand.
- One language for the API, the worker and the tooling.

## Considered options

1. Python 3.14 with FastAPI, Pydantic v2, pydantic-settings and SQLAlchemy 2 on asyncpg.
2. The same stack on Python 3.13.

## Decision outcome

Chosen: option 1. Option 2 is the fallback if any library we need lacks Python 3.14 support (open question 2). Falling back changes `.python-version` and `requires-python` in `pyproject.toml`, nothing else.

## Consequences

Good:

- FastAPI generates the OpenAPI contract from typed code, so the contract cannot drift from the code.
- Pydantic validates every request and every reply.
- The ideas map closely onto Spring: a router with `Depends()` is a controller with injection, a Pydantic model is a DTO with validation, pydantic-settings is `@ConfigurationProperties`, and a service function that owns one transaction is a `@Transactional` service method.

Bad:

- Python 3.14 is recent, so some wheels may lag. Step 1 of the build checks each library (unchecked until then).
- Async code needs care: a blocking call inside a request handler stalls every other request.

## Confirmation

- `.python-version` and `requires-python` in `pyproject.toml` pin the version.
- `mypy strict` and `ruff` run on every change.

## More information

- Open question 2: does Python 3.14 suit every build and deployment image? Default: Python 3.14; 3.13 if any library lacks support.
