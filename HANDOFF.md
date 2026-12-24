<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`: `hecate migrate` (status, apply, rollback, new): reads the `migrations/` directory of the project and runs the `Migrator` of `hecate.migration` in the project's interpreter.
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-24T02:11:39Z
- last_update: 2026-12-24T00:41:39Z

## Done

## Next steps

1. Read data-access.md, cli-and-packaging.md, the `contract export` command (child process that loads the project), then write tests first for `hecate migrate`.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
