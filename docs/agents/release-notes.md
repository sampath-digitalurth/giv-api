# Build the release notes

Use this when preparing a release. Claude Code skill: `/release-notes`.

## Steps

1. **Confirm the version and the date** with the API lead. Stop and ask if they were not given.

2. **Build the section:** `uv run poe release-notes`. Run `uv run poe release-notes --help` for its options. It gathers the notes in `changes/` into a new section of `CHANGELOG.md`, grouped by type.

3. **Read the new section.**
   - Each line is plain and says what changed for the people who use the API.
   - No health data, names, emails, secrets or internal host names.
   - Breaking contract changes come first, each with what the mobile lanes must change.

4. **Check the runbooks** in `docs/runbooks/` against the code: the commands, job names and settings they mention must still exist. Fix small mismatches, and list bigger ones in the pull request.

5. **Verify:** `uv run poe verify`.

6. **Open the pull request** "Release <version>". A person merges it and tags the contract version. Agents never tag, push to main or merge.

## Stop and ask

- The version or the date is unknown.
- A note in `changes/` is unclear and its pull request does not explain it.
