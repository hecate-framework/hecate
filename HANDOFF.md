<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Third-party dependencies page of the documentation website (owner request of 2026-12-05)
- status: in-progress
- lock_until: 2026-12-06T15:34:44Z
- last_update: 2026-12-06T14:04:44Z

## Done

- Claimed the item (branch and draft pull request 264).
- Task `gen-third-party-page` (tools/lib/third_party.lua, tools/tasks/gen_third_party_page.lua, tools/tests/third_party_test.lua), English page `website/maintainer/en/third-party-dependencies.md` generated and committed, `--check` added to the `gen-* --check` loop of ci.yml, catalogue (automation.md), CHANGELOG and OUTLINE updated. Merged main (it had moved on: pull request 255 merged).

## Next steps

1. French translation of the page with `translator-fr`, then `check-translations --stamp`.
2. Decide with the owner: rocks table is empty (no third-party Lua rock is declared; luv is not in the rockspecs, see doubts).
3. Reviewers (`terminology-reviewer`, `docs-writer`), tick the roadmap item, delete HANDOFF.md, ready for review once CI is green on three platforms.

## Decisions taken (and where they are recorded)

- The page is committed (not git-ignored) so that a stale page fails `--check` and the translation has a stable source; in the maintainer tree (work on Hecate itself).

## Doubts and questions for the owner

- The `luv >= 1.53.0, < 1.54` dependency of `hecate-reactor` (OQ-153, commit 53874ea) was dropped by the regeneration of rockspecs in 8a9be42: `gen-rockspecs` rebuilds `dependencies` from the README row, which only knows `hecate-*` rocks. A released `hecate-reactor` would not declare luv. Not fixed in this pull request (out of scope); the owner is told. Once it is declared again, the Lua rocks section of the page lists it by itself.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
lua tools/run.lua gen-third-party-page --check
lua tools/harness/run_file.lua tools/tests/third_party_test.lua tools tools/lib
```
