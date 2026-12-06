<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`: hardening and test gaps left by the review of the `cli` item (security, cross-platform and test reviews of pull request 231) (docs/roadmap.md, Phase 3)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-06T17:11:23Z
- last_update: 2026-12-06T15:41:23Z

## Done

- Claimed the item (branch and draft pull request).

## Next steps

1. Split the item into steps of about 30 minutes, starting with the pure Lua ones: negative cases and property tests of
   `constraint` and `manifest_edit`, symlink-aware `inside_project`, `--` before script paths, `git show --end-of-options`.
2. Then the stricter lock and rockspec parsing, the native rock check, `hecate package` `config/`, systemd options.
3. Then the end to end tests (real `git show`, `hecate package`, spaces and non-ASCII directories), the CI strictness of `cli_bundle_test`.
4. The two unexplained CI failures stay open until they come back with a log (do not retry blindly).

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
