# contracts

`openapi.json` is the API contract (ADR-0008): the mobile lanes build their clients from
it. It is generated from the code by `uv run poe docs` and committed, so every change to
the contract shows up in review.

- Never edit it by hand: the Claude Code hook refuses, and
  `tests/contract/test_openapi_snapshot.py` fails when it differs from the code.
- CI compares it with `main` and flags breaking changes (removed fields, new required
  fields, changed types). A breaking change needs a note in `changes/` with
  `type: breaking` and a word with the mobile lanes first.
- On a fresh copy of the repository the file appears after the first `uv run poe docs`.
