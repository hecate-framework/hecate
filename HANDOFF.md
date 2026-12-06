<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Third-party dependencies page of the documentation website (owner request of 2026-12-05)
- status: in-progress
- lock_until: 2026-12-06T16:00:45Z
- last_update: 2026-12-06T14:30:45Z

## Done

- Claimed the item (branch and draft pull request 264).
- Task `gen-third-party-page` (tools/lib/third_party.lua, tools/tasks/gen_third_party_page.lua, tools/tests/third_party_test.lua), English page `website/maintainer/en/third-party-dependencies.md` generated and committed, `--check` added to the `gen-* --check` loop of ci.yml, catalogue (automation.md), CHANGELOG and OUTLINE updated. Merged main (it had moved on: pull request 255 merged).
- French page `website/maintainer/fr/third-party-dependencies.md` translated and stamped; main merged again (pull request 266: luv is back in the rockspec) and the page regenerated with luv.

## Next steps

1. Reviewers (`terminology-reviewer`, `docs-writer`), tick the roadmap item, delete HANDOFF.md, ready for review once CI is green on three platforms.

## Decisions taken (and where they are recorded)

- Known consequence: the French page carries the hash of the whole English page, so a change of the generated English page (a crate version) fails `check-translations` until the French page is re-stamped. Cheapest remedy if it hurts: have `gen-third-party-page` write the French page too.

- The page is committed (not git-ignored) so that a stale page fails `--check` and the translation has a stable source; in the maintainer tree (work on Hecate itself).

## Doubts and questions for the owner

- None open. The lost `luv` dependency of `hecate-reactor` (a regeneration by `gen-rockspecs` dropped it) is fixed in pull request 266; once it is merged and `main` is merged here, the Lua rocks section of the page lists `luv` by itself (regenerate with `gen-third-party-page`).

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
lua tools/run.lua gen-third-party-page --check
lua tools/harness/run_file.lua tools/tests/third_party_test.lua tools tools/lib
```
