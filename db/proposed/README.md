# db/proposed: changes we ask the team to make

The team's SQL in `db/schema/` is the database. When the API needs a table, column, rule
or grant it does not have, write the change here as a numbered file and send it to the
team. The loader never runs these files.

| File | Asks for | Why | State |
| --- | --- | --- | --- |
| `0001_first_slice_changes.sql` | Seven table changes (C2 to C8) and the rule changes R1, R2, R3, R5, R6 | Cheap before real rows exist; blocked after | With the team; not run on a database yet |
| `0002_partition_function_for_service.sql` | `ensure_month_partition` runs as its owner, callable by `giv_service` only | The audit partition job runs with the service key, which may not create tables | New; the job's database test is marked xfail until it lands |

## How a proposal ends

1. The team adopts it into its own SQL, possibly changed.
2. Sync the new version: `uv run poe sync-schema --from <folder> --version <x.y>`.
3. Delete the proposal file, remove its row above, and remove any `xfail` that waited for it.
4. Note it in `changes/`.

Each file starts with a short header: what it changes, why, and whether it has been run.
