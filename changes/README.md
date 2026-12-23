# changes

One short note per change that touches `src/`, written in the same pull request.
`uv run poe checks` fails a branch that changes `src/` without adding a note here.
`uv run poe release-notes --version <x.y.z>` turns the notes into `CHANGELOG.md` and
removes them.

File name: `YYYY-MM-DD-short-slug.md`. Content:

```
---
type: feature
refs: [HOME-06, AC-HOME-06.2]
---
GET /v1/config returns the newest bottom_tabs value in effect.
```

| type | Means |
| --- | --- |
| `feature` | New behaviour a user or the app can see |
| `fix` | A bug fixed; refs name the bug and the criterion |
| `breaking` | The API contract changes in a way old apps notice: talk to the mobile lanes first |
| `security` | A fix or hardening that matters for privacy or safety |
| `internal` | No visible change: refactoring, tooling, docs |

Write for the team, in one or two plain sentences. No personal data, no secrets.
