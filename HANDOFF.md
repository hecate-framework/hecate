<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`: hardening and test gaps left by the review of the `cli` item (security, cross-platform and test reviews of pull request 231) (docs/roadmap.md, Phase 3)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- owner: session `01Mdjhq5UAXbGzzb5ZR5zTra`, the owner asked (2026-12-06) to lock this pull request for this run: no other relay run continues it.
- lock_until: 2026-12-07T00:13:12Z
- last_update: 2026-12-06T22:43:12Z

## Done

- Review pass (security, cross-platform and test reviewers) fixed: control characters escaped in every lock message; `hecate package` now lists `config/` and passes `tar` explicit members (no `--exclude`, which also hit `src/config` and vendored rocks); Windows temp dirs, cleanup on failure, no vacuous git test in CI; git 2.24 documented. Not done: C1 control characters in a lock source (low); case-folding is by file name only.

- Recorded OQ-159 (symlink check, needs the owner), OQ-160 (native libraries), OQ-161 (the two unexplained CI failures) with mirror issues 274 to 276; the roadmap item is ticked with those deferrals named.

- End to end test of `test`, `doctor`, `contract`, `generate systemd` in a directory with a space and non-ASCII characters (space only on Windows: the test's own Lua cannot name the directory; the bundle test covers non-ASCII there).

- Native rock check: `checksum_of = "portable_files"` (rockspec + Lua modules and scripts of a native rock, compiled libraries excluded), additive in the lock format; tests first. Compiled libraries stay uncovered (recorded in the known limitations).

- Fix: the package end to end test failed on Windows only (CI run 47702126202): `cmd.exe` builtins refuse `/` in paths and `popen` needs an outer pair of quotes. Fixed in the test; unverified locally (Linux only), check the Windows job.

- Step 11: real `git show` end to end test of `contract diff <ref>` (real git repository, directory with a space).

- Step 10: real `hecate package` end to end test (real fs and tar, space and non-ASCII directory; the digest is stubbed). Locally run tests with `LUA_CPATH="/opt/lua-5.5/lib/lua/5.5/?.so;;"` or the files requiring `hecate.reactor` fail to load.

- Step 9: `runner_test` and `completion_shells_test` run the interpreter that runs the tests (`arg[-1]`) instead of `lua` from the PATH.

- Step 7: reproducible property test of the lock round trip. Step 8: `cli_bundle_test` fails instead of returning early in CI (not exercised locally: a Lua to link exists here).

- Step 6: `generate systemd` warns (stderr and a unit comment) when no `--user` is given. No invented default user: a default account would be a decision for the owner.

- Step 5: `generate systemd` adds RestrictSUIDSGID, LockPersonality, ProtectKernelTunables, ProtectControlGroups; ProtectSystem/ProtectHome deliberately left out (the service writes in its directory), tests first.

- Step 4: `hecate package` leaves secret-looking files of `config/` out (`--exclude` patterns; checked with real tar), tests first.

- Step 3: stricter parsing of untrusted lock text (`hecate.lock` names, versions, sources; `luarocks.lock` pins), tests first.

- Claimed the item (branch and draft pull request 269).
- Step 2: `git show --end-of-options` in `contract diff`; a script path starting with `-` is run as `./-x.lua` (`hecate run`), tests first.
- Step 1: negative cases and reproducible property tests of `constraint` (order antisymmetric and transitive, operators partition the versions, odd text) and `manifest_edit` (set then remove round trip, hostile names, non-manifest text).

## Next steps

1. Review pass (security, cross-platform, test reviewers), fix what they find, then finish: delete this file, mark the pull request ready, ask for the owner's review.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- Symlink-aware `inside_project` needs `reactor.fs.realpath` (luv `fs_realpath`; `hecate.reactor` has none and `cli` may not use luv directly). It is a change in another package, so it is NOT done here (package rule). Proposal: add `fs.realpath` to `hecate.reactor` (a small, tested addition, tried and reverted in this run), then use it in `hecate run`. Owner: allow this cross-package change, or accept the limit.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
