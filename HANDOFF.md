<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `hecate generate workflow` (ci, contract, docs-pages done; release to do) and its templates; regenerate the monorepo website.yml with it (docs/roadmap.md, Phase 3)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-06T15:57:09Z
- last_update: 2026-12-06T14:27:09Z

## Done

- Claimed the item (branch and draft pull request).

## Next steps

1. Tests first, then the `release` kind in `templates/workflows.lua` and `generate_workflow.lua` (tag push, matrix build, `hecate package`, draft GitHub Release with archives and `.sha256`).
2. Record OQ: the spec says `release` = package and publish rocks, but `hecate publish` does not exist; conservative default = release archive only.
3. Docs (cli-and-packaging.md, README, website how-to), CHANGELOG, roadmap, review with `api-reviewer`/`security-reviewer`.
4. The monorepo `website.yml` has custom steps (wasm, download page); assess whether it can be regenerated, else record why.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
