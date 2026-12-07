# Agent context — `tools/`

Specialist agent: `ci-engineer`. Specification: `docs/architecture/automation.md`,
ADR 0015.

- Tasks live in `tools/tasks/<task>.lua` and export `{ description, run(args) }`.
- Tools may only use the Lua 5.5 standard library, LuaRocks-installed development rocks
  whose versions are pinned in `tools/bootstrap/bootstrap.sh` and `bootstrap.ps1`, and `tools/lib/`. They must not require
  Hecate packages (except `check-*` tasks that inspect them as files), with one exception: the tests under
  `tools/tests` use `hecate.test`, so that no test lives outside the one framework (owner decision, 2026-11-16), and the
  task `test` starts `hecate test` (the command of the checkout), which does the running.
- Every new task: add it to the catalogue table in automation.md (status column), give it
  a `--json` report, test it on fixtures under `tools/tests/`.
- Workflows in `.github/workflows/` call `tools/run.lua` tasks, and `packages/cli/bin/hecate.lua test` for the tests (the command of a project, started from the checkout).
