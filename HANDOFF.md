<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `test`: the repository's own tests run under `hecate.test`, and the bootstrap harness is deleted (ADR 0008)
- status: in-progress
- lock_until: 2026-12-08T11:11:29Z
- last_update: 2026-12-08T09:41:29Z

## Done

- Step 1a: `timeout` and `leaks` options of `Runner`/`run_parallel` and `--timeout`, `--leaks` of `hecate test` (tests, docs, CHANGELOG). Commit: see `git log`.
- Claimed (the relay issue 283 said nothing was startable, but this item and the Windows job object item are unblocked).

## Next steps

1. Step 1b: give `hecate test` the other harness features: LCOV coverage with thresholds,
   examples runner, command-line entry for the `test`, `coverage`, `leaks` tasks (read packages/cli/src/hecate/cli/commands/tests.lua and tools/harness/run_file.lua first).
2. Case field to run tests outside a reactor (design it), then migrate test files (about 260) in batches.
3. Delete tools/harness; update docs, CHANGELOG, roadmap.

## Decisions taken (and where they are recorded)

- Timeout is a reactor deadline on the real clock (hecate.test cannot require luv; only reactor may): delivered at suspension points only. The count hook of the harness is not ported: debug hooks are per coroutine and tests run in coroutines. A virtual-clock test is not bounded (deadlocks are reported by the reactor). Leaks use `Reactor.open_handles()` around each test. Not recorded in open-questions (deliberate limit, documented in the README).

## Doubts and questions for the owner

- Roadmap item "cli, reactor: stop the whole tree on Windows" is also startable; left for a later run.

## Commands to re-run

```sh
export LUA_CPATH="/opt/lua-5.5/lib/lua/5.5/?.so;;"   # luv of this VM
lua tools/run.lua build-native json
lua tools/run.lua test test; lua tools/run.lua test cli
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
