<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`, `tools`, before the first release: pin the macOS deployment target of `build-cli` (`MACOSX_DEPLOYMENT_TARGET`, architectures); resolve the executable with `realpath` when found through `PATH`; match the `.lua` extension of a script argument case-insensitively on Windows and macOS
- status: waiting-ci
- lock_until: 2026-11-30T00:43:28Z
- last_update: 2026-11-29T23:09:15Z

## Done

- Steps 2 and 3 (C host `resolve_argv0` and macOS realpath; case-insensitive `.lua` in `hecate.c` and `commands/run.lua`, test added). `hecate.c` compiles with -Wall -Wextra -Werror (syntax only); lint and typecheck ok. `test cli` cannot run here (no luv, no digest rock; 9 problems also on main). `serve.lua:172` (`.lua` in a watched tree) left as is: not a script argument.

- Step 1: `MACOSX_DEPLOYMENT_TARGET` pinned in `build-cli` (cc, cmake, cargo; default 11.0, environment wins). Lint, typecheck, changelog check run. Not tested on macOS (CI); no unit test since the task shells out (consider a pure helper if the owner wants one).

## Next steps

1. Read CI on the three platforms (run_command_test, cli_bundle_test on macOS); fix failures.
2. Tick the roadmap item, delete HANDOFF.md, mark ready for review.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
