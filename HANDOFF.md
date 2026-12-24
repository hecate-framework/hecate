<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`: `hecate migrate` (status, apply, rollback, new): reads the `migrations/` directory of the project and runs the `Migrator` of `hecate.migration` in the project's interpreter.
- status: waiting-ci             <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-24T02:29:00Z
- last_update: 2026-12-24T00:59:00Z

## Done

- Step 1 (tests first): `hecate.cli.commands.migrate` (`migrate`, `migrate status`, `migrate rollback`, `migrate new`), 14 unit tests in `migrate_command_test.lua`, registered in `init.lua` and the rockspec; child program runs `Migrator` in the project's interpreter. typecheck, lint, boundaries, links, translations, changelog ok locally.
- Step 1b: docs (en reference `cli.md`, guide `migrate-the-schema`, fr mirrors stamped), cli README, CHANGELOG, `cli-and-packaging.md`, OQ-192 (issue #367).

## Next steps

1. Check CI of the branch on the three platforms; fix failures.
2. An integration test of the child program against a real SQLite once `hecate-sqlite` is on `main` (the drivers are still in open PRs #347, #349, #356: the driver `connect(url)` signature is assumed, OQ-192 point 2). Until then the child program is covered only by the unit tests with a fake process.
3. `/review-package` on cli (api-reviewer, dx-reviewer, security-reviewer for the URL handling), then tick the roadmap item and mark ready.

## Decisions taken (and where they are recorded)

- URL source, driver by scheme, directory, file naming: OQ-192 (`docs/open-questions.md`, issue #367).

## Doubts and questions for the owner

- OQ-192.

## Commands to re-run

```sh
eval "$(luarocks path)"; lua tools/run.lua build-native json
lua packages/cli/bin/hecate.lua test packages/cli/tests/unit/migrate_command_test.lua
lua tools/run.lua setup-luals; lua tools/run.lua typecheck
```
