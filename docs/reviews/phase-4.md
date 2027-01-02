# Phase 4 gate report

Date: 2027-01-01, branch `claude/relay-phase-4-gate` (pull request 390), Linux (Ubuntu 24.04 x86_64, Lua 5.5.1; PostgreSQL
16, MariaDB 10.11, Redis 7.0 locally; MySQL, the other server versions, macOS and Windows in CI). Procedure:
[Phase gates](../roadmap.md#phase-gates). One reviewer per package plus one for safe content, one for coherence and one for
check 2, run in parallel.

## 1. Completeness

| Roadmap item of Phase 4 | Evidence (test run, files) | Result |
|---|---|---|
| `http.file.response`, `reactor.fs.is_safe_name` | `test reactor` 395, `test http` 480, `test kernel` 456; `http/file.lua`, `reactor/fs.lua` | delivered; defects fixed |
| `check_address` in `net` and the client | `test net` 235; `net/tests/unit/check_address_test.lua`, `http/tests/integration/client_check_address_test.lua` | delivered; no bypass found |
| Spike OQ-18 | [report](../spikes/OQ-18-orm-pattern.md), ADR 0011 | delivered |
| `sql` | `test sql` 220; conformance and golden tests per dialect, database fixtures | delivered; defects fixed |
| `query` | `test query` 277 | delivered; defects fixed |
| `postgresql` | `test postgresql` 79 on a live server, `cargo test` and `clippy` | delivered; one silent data loss fixed |
| `sqlite` | `test sqlite` 154 with `--leaks`, `clippy` | delivered; defects fixed |
| `mysql` | `test mysql` 61 on MariaDB with verified TLS, `cargo test` | delivered; one silent data loss fixed; MySQL in CI |
| `redis` | `test redis` on a live server; CI job added (there was none) | delivered; defects fixed |
| `migration` | `test migration` 23, examples | delivered; defects fixed |
| `cli`: `hecate migrate` | `migrate_command_test.lua` 38; real runs on SQLite and PostgreSQL | delivered; defects fixed |
| `orm` | `test orm` 55 | delivered; `orm.relation` and the writing of typed attributes (OQ-204) were missing and are built |
| `examples/crud` | `test examples/crud` on PostgreSQL, SQLite, MariaDB | delivered; one defect fixed |
| Database benchmarks | [Phase 4 benchmarks](phase-4-benchmarks.md) | delivered (OQ-202) |
| Docker image `hecateframework/dev` | `check-docker`; `docker/dev/` | delivered (not built locally) |
| Complexity annotation (ADR 0035) | `check-annotations` now covers `core`, `query` and the seven data-access packages; `website.yml` checks the reference rows | delivered; blocks were missing and are added |
| `query.Evaluator`, `Plan`, conformance | `evaluator_test.lua`; run by `sql` | delivered |
| Security findings rule | `automation.md`, `SECURITY.md`, workflows | delivered |

## 2. Findings fixed in the gate

The list is the `[Unreleased]` section of `CHANGELOG.md`; each fix has a test. The most serious:

| Finding | Package |
|---|---|
| `transaction` returned success although the server had rolled back after a caught statement error | `postgresql` |
| after a caught deadlock, part of a transaction was committed in autocommit | `mysql` |
| `$2, $1` bound the values to the wrong places; a Rust panic left a connection busy for ever | `sqlite` |
| `commit` did not order writes; `find` with a `nil` key value returned an arbitrary entity | `orm` |
| `--to` on an applied target applied everything after it; a CRLF checkout gave `checksum_mismatch` | `migration` |
| a valid tree with more than 10000 parameters did not compile | `query` |
| passwords in error messages, a logged pool or a logged driver | `sql` and drivers |

## 3. Coherence

A first pass was too shallow: it left pages saying that data access did not exist. Two further passes followed, one over the
English and engineering files (prose read, code blocks not), one over the French pages.

Code against ADRs, specifications, READMEs, glossary, roadmap, website (English and French), `automation.md`, `llms.txt`
and `README.md`. Stale and false statements were corrected; duplicate open rows OQ-173 to OQ-180 removed; the code
reference now includes the data-access packages. What only the owner may change (Accepted ADRs, `CLAUDE.md` files) is
OQ-206.

## 4. Safe content (OQ-111)

Audited: messages and `logger:*` calls of `query`, `sql`, the three drivers (Lua and Rust), `redis`, `migration`, `orm`,
`hecate migrate`, `examples/crud`, `http.file`; canary probes with URLs holding passwords in eight malformed shapes, live
refusals on PostgreSQL, SQLite and Redis, the `json_lines` and memory sinks; test
`packages/sqlite/tests/unit/safe_content_canary_test.lua`. Bound parameters are never logged; statement text only at
`debug`. Leaks found are fixed (section 2); `database_url`, `dsn` and `connection_string` joined `log.DEFAULT_REDACT`;
the production checklist has a new section. Remaining: server messages that quote a value (OQ-205).

## 5. Deferred

Written into the Phase 5 items of the roadmap: translator cost (with the ORM profile), chunked file responses, the `redis` features not yet delivered, the `sqlx` TLS release (OQ-197: 0.9.1 is still the newest),
sanitizer, fuzz and leak coverage of the drivers, a lock for concurrent `hecate migrate`, the `crud` project template.
Known limitations: OQ-207.

## 6. Open questions

All decided by the owner on 2027-01-01 (`docs/open-questions.md`, "Resolved"): OQ-70 (with the `websocket` item),
OQ-185 (worth building, Phase 5), OQ-204 (built in this gate, booleans included), OQ-205 (messages kept), OQ-206
(documents updated), OQ-208 (typed values confirmed). OQ-207 (known limitations) was decided on 2027-01-02.

Built after the first verdict, at the owner's request: the ORM writes and reads dates, timestamps, decimals, UUIDs,
booleans and arrays; ORM tests run on PostgreSQL, MySQL, MariaDB and SQLite (ADR 0011). The vision's comparison with
FastAPI and SQLAlchemy was measured and is not met ([benchmarks](phase-4-benchmarks.md)).

## 7. It works

| Check | Result (Linux, on the gate branch) |
|---|---|
| Static gates (`check-*`, `lint`, `gen-* --check`, `validate-openapi`), `typecheck` | ok |
| Tests of every package, `tools`, the examples (2027-01-02) | 5013 tests, 5009 passed; the 4 errors are the `digest` rock, absent from this machine and installed in CI. core 174, reactor 395, net 235, json 180, log 96, doc 535, http 480, router 105, schema 349, container 88, config 134, kernel 456, hecate 6, openapi 92, test 290, cli 349 run, unicode 40, unicode-data 11, sql 236, query 284, sqlite 156, postgresql 82, mysql 63, redis 44, orm 110, migration 23, tools 640 |
| Exit criterion: `examples/crud` with `hecate migrate` (apply, rollback, status) | PostgreSQL 16, MariaDB 10.11 and SQLite locally; MySQL 8.4 and 9.7, MariaDB 11.4 and 11.8, PostgreSQL 18 and 19 in `integration.yml` run 53172622899 (head of #382, same tree as `main`) |
| CI of `main` (4a51476) | `ci` green on Linux, macOS and Windows; `benchmarks`, `docs`, `website`, `split` green |

`integration.yml` does not run on a push to `main`: the run on the head of the gate's pull request is the one that covers
the gate's driver fixes against real MySQL.

### OQ-193 and OQ-197

The drivers no longer copy rows (they hand `sql.ResultSet` ready tuples, ADR 0037), so that cost is gone. Value objects
are built 17 to 18 % faster (`Date` 228 to 190 ms, `Timestamp` with its `Date` 514 to 422 ms per 100 000, indicative). The
rest comes from the representation of value objects and is deferred to the roadmap. `sqlx` has not released its TLS rework
(newest release: 0.9.1), so `hecate.mysql` is unchanged and the upgrade is a Phase 5 item.

### Found after the first verdict (2027-01-02)

The first verdict said that no gap was open, which was too early. Fixed since, each with a test: `add_constraint` and
`drop_constraint` were translated by no dialect, so a migration that used them failed; the SQL evaluators refused to
compile definition statements, `update` and `with`; a `COPY` source or sink that used its own connection waited for ever.
Kept as limits (OQ-207 and the `orm` README). `sql.Decimal` values that differ only in scale are now equal (owner).

The sweep of the complexity blocks over the other packages is a Phase 5 item (owner).

## 8. Verdict

No open gap in the five checks, and every listed question has an owner decision: **the gate is ticked**. Releasing `0.2.0`
is a separate step: no release candidate has been built or installed with the database drivers.
