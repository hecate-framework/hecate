<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: none (fix of flaky `sqlite` tests of `main`, seen on #377)
- status: waiting-ci          <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-31T02:26:02Z
- last_update: 2026-12-31T00:56:02Z

## Done

- Step 1: the three tests fixed (`inline_test.lua`, `driver_cases.lua`); `test sqlite` passed 5 times on Linux; with a native module mutated to hold the reactor, the two inline tests fail. typecheck, lint, check-changelog ok.

## Next steps

1. CI green on the three platforms: delete this file, mark the pull request ready.

## Commands to re-run

```sh
eval "$(luarocks path)"
lua tools/run.lua build-native sqlite   # also: json, net
lua tools/run.lua test sqlite
```
