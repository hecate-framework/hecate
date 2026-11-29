<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`, `tools`, before the first release: pin the macOS deployment target of `build-cli` (`MACOSX_DEPLOYMENT_TARGET`, architectures); resolve the executable with `realpath` when found through `PATH`; match the `.lua` extension of a script argument case-insensitively on Windows and macOS
- status: in-progress
- lock_until: 2026-11-30T00:41:05Z
- last_update: 2026-11-29T23:09:15Z

## Done

- Step 1: `MACOSX_DEPLOYMENT_TARGET` pinned in `build-cli` (cc, cmake, cargo; default 11.0, environment wins). Lint, typecheck, changelog check run. Not tested on macOS (CI); no unit test since the task shells out (consider a pure helper if the owner wants one).

## Next steps

1. Resolve the executable path with `realpath` when `argv[0]` is bare (C host or `hecate.cli` runtime).
2. Case-insensitive `.lua` extension on Windows and macOS (`run.lua` and other script-argument matches), test first.
3. Changelog, README, tick the item.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
