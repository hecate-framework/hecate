<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `hecate generate compose` (owner request of 2026-12-01), after the Docker images item.
- status: waiting-ci            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-04T08:15:32Z
- last_update: 2026-12-04T06:45:32Z

## Done

- `generate compose [dev|prod]` (`commands/generate_compose.lua`, `templates/compose.lua`, tests incl. drift check against `docker/compose/`), reference page, architecture table, README, changelog. Lint, typecheck, glossary, links, docs-examples ok; compose and systemd unit tests pass (the `--json` systemd test needs the native json module, absent here).

## Next steps

1. Read CI on the three platforms; fix failures.
2. French page of `reference/cli` is not updated (translator-fr, with the other French pages), then delete this file, tick the roadmap item, mark ready.

## Decisions taken (and where they are recorded)

- Default kind `dev`; default output `docker-compose.yml`; in `dev` the "replace <version>" sentence of the comment is replaced by a note that the tag is the generating version.

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals
lua tools/run.lua typecheck
```
