# Sync the team's database scripts

Use this when the database owner issues a new version of the SQL. Claude Code skill: `/sync-schema`.

`db/schema/` is a read-only copy of the team's scripts. The protect-paths hook blocks any edit there, and the checksum check fails if a file differs from its recorded checksum. Never edit it by hand.

## Steps

1. **Get the source and the version** from the database owner: the folder holding the scripts, and the version number. Stop and ask if either is unclear.

2. **Copy them in:** `uv run poe sync-schema --from <folder> --version <x.y>`. It copies the scripts into `db/schema/` and records their checksums and run order.

3. **Read the diff of `db/schema/`.** List new tables, new or changed columns, CHECK lists, unique keys, functions, and changes in `rls_policies.sql`.

4. **Update the code to match.**
   - `models.py` in each module that maps a changed table, for the columns it uses.
   - The StrEnum copies in `src/giv/core/types.py`, for changed CHECK lists.
   - Repositories whose SQL touches changed columns.
   - The notes in each affected module's `AGENTS.md`: put the proposed lines in the pull request, because a hook stops agents editing it.

5. **Run the database tests:** `uv run poe test-db`. The schema contract test checks that every mapped column exists with the right type and that each StrEnum matches its CHECK list. The access tests check that outsiders still see nothing.

6. **Verify:** `uv run poe verify`. Run `uv run poe docs` too if the contract changed.

7. **Close.** Add a `changes/` note with `type: internal` and `refs:` naming the schema version; use `feature` or `breaking` instead if callers see the change. The database owner reviews the pull request.

## Schema changes we need

When a feature needs a table, column, key, function or policy that `db/schema/` does not hold:

1. Leave `db/schema/` alone.
2. Write a numbered script in `db/proposed/`, named `NNNN_<slug>.sql` with the next free number. Its header says what changes, why, which sub-feature needs it, and why it only adds: after Sprint 1, migrations only add.
3. Open an issue for the database owner that links the script.
4. Record the dependency in the spec's Open questions, with the default we build to meanwhile.
5. Nothing in `src/` uses the change until the owner merges it and it arrives through `uv run poe sync-schema`. The contract test fails if code uses a column that `db/schema/` does not hold.

## Stop and ask

- The source or the version is unclear.
- The new SQL drops or renames something the code uses.
- A policy change would let a user see rows they could not see before.
