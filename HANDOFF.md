<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Release automation: release.yml, docker.yml, cli-e2e.yml, website.yml and the release tasks (OQ-46 modules, LICENSES-rust in binary rocks, binary rock per platform)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-01T14:15:00Z
- last_update: 2026-12-01T12:45:00Z

## Done

- `release.yml`: job `binary-rocks` (3 platforms, `pack-rock net` and `json`, artifacts `rocks-*`), PR paths extended. Unverified until CI runs.

- Task `pack-rock <package>` (`tools/tasks/pack_rock.lua`, tests with a faked LuaRocks, automation.md, changelog); `build_native.targets`. Not run against a real LuaRocks yet (no native build in this session): check it in the `release.yml` wiring.

- Binary rock, part 1: pure helpers `rockspec.binary_text` and `licence_page_problems` (tests), licence page check in `check-rockspecs`. Lint, typecheck, check-rockspecs ok.

- OQ-46: `build.modules` generated from `src/` and checked (`rockspec.module_name/modules_block/module_problems`, tests, automation.md, changelog).

- `pack-rock`: CI run showed `File not found: tools/../.hecate/.../hecate-net-0.0.0-1.rockspec` (relative root + `cd stage`); now passes the bare rockspec file name. Lint ok; tools tests only fail on pre-existing missing native modules (hello example, tcp_echo bench).

- `pack-rock`: CI run (3 platforms) failed on `Could not satisfy dependency hecate-core` (unpublished rocks); now `--deps-mode none`. Lint/tests below; CI rerun pending.

- `binary-rocks`: CI (3 platforms) showed macOS and Linux passing and Windows failing at link (`/usr/bin/link` of Git's bash shadowed MSVC `link.exe`); the pack step now runs under `pwsh` on every platform. CI rerun pending.

## Next steps

0. Session 2026-12-01 12:45: the PR was `dirty` (CHANGELOG.md conflict with main), which is why the last two pushes ran no workflow. Merged main into the branch (CHANGELOG entries of both sides kept; typecheck, check-changelog ok). Check that CI now runs.

0. Session 2026-12-01 09:40: `lua tools/run.lua pack-rock net` run locally on Linux: ok (28-file rock with native module). Commit 4dd85c9 (pwsh fix) has no `release`/`ci` workflow run on GitHub (only pr-hygiene): CI could not be checked; I cannot trigger it without an empty commit (forbidden). Next push will trigger it.

1. Check CI of the rehearsal: the `binary-rocks` job (first real run of `pack-rock` with LuaRocks, on three platforms; fix what it shows).
2. `release *` tasks; `docker.yml` arrives with PR 237, `cli-e2e.yml` and `website.yml` to verify.
3. Tick the item only when all parts are done (publishing stays an owner gate).

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
