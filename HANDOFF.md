<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `mysql`: MySQL and MariaDB protocol, `caching_sha2_password`, TLS (`mysql_native_password` unsupported: OQ-45, resolved).
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-22T11:20:00Z
- last_update: 2026-12-22T09:50:00Z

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

- Step 5 (2026-12-22): `tests/integration/server_test.lua` (conformance suite + parameters, temporary table, rollback, server error) run against a real **MySQL 8.0.46** (apt `mysql-server-8.0`, started in `spikes/mysql` with the `packages/net` fixture certificate; user `IDENTIFIED WITH caching_sha2_password`): 18 assertions pass. Env: `HECATE_MYSQL_URL=mysql://hecate:secretpw@localhost:33069/hecate_test?tls=true`, `HECATE_MYSQL_CA_FILE=packages/net/tests/fixtures/ca.pem`, `luasodium` installed (`apt install libsodium-dev; luarocks install luasodium`), `build-native json net`. MariaDB 10.11 cannot be tested: it offers only `mysql_native_password`/`ed25519` (the driver refuses them, OQ-45), so the MariaDB row of the matrix needs a MariaDB with `caching_sha2_password` (none yet) or an owner decision. The unit `examples_test` fails against this server only because the examples connect without the CA: expected in this setup.

- Resumed 2026-12-22 (03:45Z): CI of 6693614 green except markdownlint (MD029 in this file, fixed); merged `origin/main` (CHANGELOG conflict with redis, both kept).

- Step 6 (2026-12-22): review pass (pkg-mysql): fixed the unbounded `AuthSwitchRequest` loop and the microsecond overflow (tests first), README brought up to date, benchmark `mysql/protocol` (text row parse 614k/s, binary row decode 80k/s, execute encode 243k/s; scramble not measured, no luasodium). 80 tests, typecheck, lint, boundaries ok.

- Resumed 2026-12-22 (09:45Z): unit tests for `binary.parse_row` (TIME, YEAR, unsigned BIGINT, zero dates, truncated rows); deferred review findings and the `sql` doubts recorded as OQ-188 (#361). 85 tests, typecheck, lint ok. macOS run of b9c9ef2 was cancelled: new push re-runs CI.

## Next steps

1. Owner: MariaDB support question above (record as OQ if wanted); `integration.yml` has no MySQL service (ci-engineer, then `HECATE_REQUIRE_MYSQL=1`).
2. Check the new CI runs, then roadmap tick and finish.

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
