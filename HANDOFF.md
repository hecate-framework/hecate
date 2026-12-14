<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `http`, `kernel`: a response helper that sends a file named by untrusted input from inside a root (OQ-168 option 3), and the same rule for the names written into an archive (first item of Phase 4)
- status: waiting-ci            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-14T23:02:30Z
- last_update: 2026-12-14T21:32:30Z

## Done

- Kernel test and README line; reviewers (api, security) run and their findings applied: unknown options refused, `http.file.is_safe_name` dropped (use `reactor.fs.is_safe_name`), `too_large` is an `IoError`, name-driven errnos and long names answer 404, hidden segments refused (`allow_hidden`), CSP sandbox for active types.

- `http.file` (`response`, `is_safe_name`, `content_type_of`) and `reactor.fs.is_safe_name`, tests first (`packages/http/tests/unit/file_test.lua`, `fs_within_test.lua`), README, changelog, EN and FR guide section (serve-http). Typecheck, lint, http and reactor tests pass locally.

## Next steps

1. Wait for CI on the three platforms; fix failures.
2. When green: record in the roadmap that streaming of large files is deferred, tick the item, delete HANDOFF.md, mark PR ready, ask owner review.

## Decisions taken (and where they are recorded)

- The helper lives in `hecate.http.file` (http depends on reactor); the archive rule is `fs.is_safe_name`, the same rules as `resolve_within`, exposed for names read from archives. No archive writer exists yet in the repository (`hecate package` lists its own files).
- The file is read whole, bounded by `max_size` (16 MiB default); streaming is deferred.

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
eval "$(luarocks path)"; lua tools/run.lua test http   # needs build-native json and http first
```
