<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Release automation: release.yml, docker.yml, cli-e2e.yml, website.yml and the release tasks (OQ-46 modules, LICENSES-rust in binary rocks, binary rock per platform)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-11-30T00:35:32Z
- last_update: 2026-11-29T23:05:32Z

## Done

- OQ-46: `build.modules` generated from `src/` and checked (`rockspec.module_name/modules_block/module_problems`, tests, automation.md, changelog).

## Next steps

1. Binary rock per platform for the native modules of `net` and `json` (ADR 0021), shipping `native/LICENSES-rust.md` as licence file; `check-rockspecs` or the `release` tasks verify it.
2. `release *` tasks; align `release.yml`; `docker.yml` arrives with PR 237, `cli-e2e.yml` and `website.yml` to verify.
3. Tick the item only when all parts are done (publishing stays an owner gate).

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
