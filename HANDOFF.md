<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `mysql`: MySQL and MariaDB protocol, `caching_sha2_password`, TLS (`mysql_native_password` unsupported: OQ-45, resolved).
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-21T23:14:00Z
- last_update: 2026-12-21T21:44:00Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` is not merged yet. Merged `origin/main`.

- Step 1: packet codec, handshake, `caching_sha2_password`, TLS, errors, scripted server, 39 tests (commit f568f40). OQ-186 recorded (issue #358; renumbered from 181, which postgresql uses). The sha256 reference-vector test is skipped here (no luasodium): CI must run it.

- Resumed 2026-12-20 (21:50Z): CI of 26b0958 failed (ubuntu `check-annotations` on `testing.lua`, markdownlint MD056 on the OQ-186 row, stale `packages/README.md` and third-party page). Fixed all; 39 tests, typecheck, lint, annotations ok locally. Check the new CI runs.

- Step 2: text protocol (`text.lua`, COM_QUERY/ping/reset), `Connection` and `Driver` implementing `hecate.sql`, `mysql.connect`; 63 tests, conformance suite passing except the prepared-statement case (removed in `driver_test.lua` until step 3: put it back). Gates ok locally.

- Step 3 (2026-12-21): prepared statements: `binary.lua`, `statement.lua`, `Connection:prepare`, `execute` with parameters (prepare, run, close), conformance prepared-statement test restored; 65 tests, lint, typecheck, boundaries, rockspecs ok. Timestamps with a non-zero offset are refused (DATETIME has no zone): to confirm. Text-protocol dates stay text, binary rows give `Date`/`Timestamp`: align in the codecs step.

- Resumed 2026-12-21 (06:40Z): CI of b41916d failed only on markdownlint (MD031/MD032, `packages/mysql/README.md`: the two prepared-statement bullets sat under the layout fence); moved them into the API list. typecheck ok. Check the new CI run.

- Step 4a (2026-12-21): text-protocol `DATE`/`DATETIME`/`TIMESTAMP` decode to `Date`/`Timestamp` like binary rows (zero date and `TIME` stay text); 66 tests, typecheck, lint ok.

- Resumed 2026-12-21 (12:45Z): merged `origin/claude/relay-sql` (sql ported to the merged `query`; open-questions conflict resolved, OQ-180 and OQ-186 kept). 66 tests, typecheck, lint, boundaries ok. Check the new CI runs.

- Resumed 2026-12-21 (15:40Z): merged `origin/claude/relay-sql` (ready for review; open-questions conflict resolved, OQ-186 kept, OQ-178/179/180 left to sql). Step 4b: guide page `use-mysql.md` (en; fr by translator), examples `connect` and `Connection.transaction` (need `HECATE_MYSQL_URL`; not run here, no MySQL in the container: CI or owner), `examples_test.lua`, README status, CHANGELOG. lint, typecheck, check-examples, check-docs-examples, check-links ok.

- Resumed 2026-12-21 (21:45Z): merged `origin/main` (#331 sql merged; no conflicts). typecheck, lint, changelog, links ok. The macOS run of ebde944 was cancelled: check the new CI runs.

## Next steps

1. Integration tests against a real MySQL and MariaDB server (`integration.yml` has no service yet: ci-engineer), then `/review-package`, benchmark, roadmap tick.
2. Check the new CI runs (macOS run of 7d08ebe was cancelled).

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- `sql/transaction.lua` builds `BEGIN ISOLATION LEVEL x` / `BEGIN READ ONLY`, invalid on MySQL; worked around in `Connection:transaction` (`SET TRANSACTION ...` then `BEGIN`). Proper fix: a dialect hook in `packages/sql`; to record as an OQ.
- `Driver:descriptor()` cannot tell MariaDB before a connection exists (reports `mysql`, version `unknown`); owner decision if the pool or translator needs it.

- OQ-186 (#358): RSA for `caching_sha2_password` without TLS.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
