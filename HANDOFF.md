<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Third-party dependencies page of the documentation website (owner request of 2026-12-05)
- status: in-progress
- lock_until: 2026-12-06T15:19:13Z
- last_update: 2026-12-06T13:49:13Z

## Done

- Claimed the item (branch and draft pull request).

## Next steps

1. Read `tools/tasks/check_licenses.lua`, `gen_rust_licences.lua`, `THIRD_PARTY_NOTICES`, `deny.toml`, `release sbom`, and how `website/maintainer` pages are built; decide the data source.
2. Write the generator task and a staleness check (tests first).
3. Generate the English page, then the French translation; update CHANGELOG and roadmap.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
