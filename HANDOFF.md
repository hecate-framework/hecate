<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `postgresql`: protocol v3, SCRAM-SHA-256 (PBKDF2 written in Lua over the HMAC-SHA-256 of `luasodium`, measured at 4096 iterations; `md5` login unsupported: OQ-45, resolved), TLS, prepared statements, COPY, LISTEN/NOTIFY.
- status: waiting-ci
- lock_until: 2026-12-24T11:24:30Z
- last_update: 2026-12-24T09:54:30Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` is not merged yet, merge #324 then #331 first.
- Step 1: message codec (`messages.lua`, backend builders in `backend.lua`, scripted stream in `scripted.lua`), startup and authentication (`connection.lua`: trust, cleartext over TLS only, SCRAM-SHA-256 in `scram.lua`/`crypto.lua`; md5/GSS refused), SSLRequest negotiation, server errors by SQLSTATE (`errors.lua`). 64 unit tests (commit a770205).
- Step 2: `connect`/`Driver`, simple and extended query protocol (statement cache, drain to ReadyForQuery, plan-change retry), type codecs (`codecs.lua`), `Statement`, transactions, `ping`/`reset`, conformance suite passing on a scripted server, loopback TCP test. 116 tests (commit dd752d2).
- Step 3: COPY in/out, LISTEN/NOTIFY, `cancel`, `pipeline`; integration tests written AND run against a real PostgreSQL 16 started in `spikes/pg` (SCRAM over TCP and TLS, md5 refusal, wrong password, all types, COPY, listen, cancel): 22 pass (commit f846b96).
- Step 4: README, guide page `use-postgresql.md`, five tested examples, benchmark `postgresql/protocol`, CHANGELOG, OQ-181 (issue #348) (commit 72dbdf5).
- Step 5: CI feedback on 72dbdf5 (ubuntu: `check-examples` wanted comments of at most 80 characters): examples reflowed; also ran `check-annotations`, `gen-catalogue`, `gen-third-party-page` (regenerated), all green locally.
- CI of 7729533 green on the three platforms (checked 2026-12-19).

- Step 6: review pass (pkg-postgresql, security-reviewer, api-reviewer); fixed: startup size limit, late `R`, SCRAM cap 100000, CopyBoth, text sanitising, annotations, `cancel` stream leak, `copy_from` cancellation, URL `connect_timeout`.

- Step 7: the password is dropped from the session options after login (test added); remaining review points recorded as OQ-181 points 11 to 17.

- Step 8: `max_rows` option (total rows per call, protocol error beyond; test; OQ-181 point 12 updated); resumed by a later run 2026-12-19, CI of 54436bd green on three platforms.

- Step 9: tests for FATAL mid-exchange and a duplicate SASLContinue (178 tests pass locally, typecheck ok).

- Step 10: test for the stale 26000 retry (once, a second failure raised); the NUL-in-startup test already existed (180 tests, typecheck ok).

- Step 11: test that a pipeline larger than the statement cache keeps the statements it still needs (181 tests, typecheck ok). CI of 58c8ce5 green on the three platforms.

- Resumed 2026-12-20: typecheck ok; 180 tests pass locally (fresh container needs `build-native json net` first; SCRAM tests skip without luasodium). Nothing left inside the package that does not need the owner.

- Resumed 2026-12-20 (12:55Z): PR was `dirty` against its base `claude/relay-sql` (no CI ran); merged it, kept both OQ rows (OQ-181, OQ-173). typecheck, adr-index, changelog, links, versions ok. Check the new CI runs.

- Resumed 2026-12-20 (15:40Z): CI of 8b118f2 green on the three platforms (ubuntu, macos, windows, markdownlint, links); typecheck ok. Nothing left inside the package without the owner.

- Resumed 2026-12-21 (18:40Z): CI of 3c90469 failed (merged `sql` treats `?` as the uniform positional placeholder and leaves `$n` untouched; `query.relation` takes an options table). Examples, guide, tests and `notify` now use `?`; `bind_parameters` also accepts native `$n` text (what the dialect translator sends) when no `?` or `:name` is found, binding values in order. Known limit: a native text with a literal jsonb `?` operator is read as a placeholder (write `??`). 156 unit tests, typecheck, lint, check-examples, check-docs-examples ok. Check the new CI runs.

## Next steps

1. Owner: OQ-181 (issue #348); merge #324 then #331 (base of this PR). `ci.yml` has no `luasodium` (SCRAM tests skip) and `integration.yml` has no PostgreSQL service (two major versions, ADR 0014 "Verification"): both are outside this package, to be added by the owner or `ci-engineer`.
2. Review findings still open (points 11-17 of OQ-181 are only recorded; fix what is cheap: `max_rows`, SASLprep limitation OQ). Old list: TLS `prefer` default allows downgrade (security 1; consider `tls=true` for non-loopback); unbounded `_parameters` accumulation; password kept in `_options` (drop after startup); `cancel` ignores TLS outcome; default startup deadline; SASLprep absent (record as known limitation OQ); notification queue overflow silently drops; typed `Notification`/`Notice` classes; `tls` option mix (`"disable"`/`false`); AuthenticationError message lacks SQLSTATE; missing tests (all added). SCRAM unit tests may SKIP without luasodium: check.
3. Not done and needed before ticking the roadmap: the integration matrix in CI, a run on macOS and Windows, a review pass (`/review-package`), the owner's answers to OQ-181.

## Decisions taken (and where they are recorded)

- `luasodium` is loaded lazily behind `hecate.postgresql.crypto` (ADR 0030; no hash of our own). PBKDF2 over a hand-composed HMAC (libsodium's `crypto_auth_hmacsha256` takes a 32-byte key only). Measured 7.7 ms per 4096 iterations (Lua 5.5, Linux).
- SCRAM iteration cap 1,000,000 (`scram.MAX_ITERATIONS`, option `max_scram_iterations`): the derivation blocks the reactor thread. No channel binding (`SCRAM-SHA-256-PLUS` not offered). No SASLprep of the password (the `unicode` package is not an allowed dependency): non-ASCII passwords that SASLprep would change fail to log in. To record as an open question with the other points at the last step.
- Server errors drop DETAIL, CONTEXT and the internal query, and the message of class 22 (data exception) is the condition name only (OQ-111).
- `Connection:close()` never suspends and sends no `Terminate` (a detached goodbye leaks a coroutine in `--leaks` tests); `Connection:terminate()` is the polite async close.

- Step 10 (2026-12-21, resumed): #331 merged; merged `origin/main` (CHANGELOG and open-questions conflicts resolved, OQ-181 kept), added the `luasodium` row to the French third-party page and stamped it (docs-checks failure of fbad6d7). typecheck, lint, links, translations ok. Check the new CI runs.

- Step 11b (2026-12-24, resumed): PR was `dirty` after #359 (orm) merged; merged `origin/main`, `packages/README.md` regenerated (`gen-catalogue`; orm in progress, postgresql in progress). typecheck, adr-index, changelog, versions, links ok. Check the new CI runs.

## Doubts and questions for the owner

- OQ-181 (issue #348): ten choices of the driver to confirm.
- CI does not install `luasodium` (`ci.yml`, outside this package): the SCRAM and crypto tests print `SKIP` there until a step installs `luasodium` and libsodium on the three platforms (ADR 0030 "Verification" says Windows and macOS builds were not checked).

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```

Local environment of this session (not committed): `luasodium` was installed with `luarocks install luasodium` (needed `apt-get install libsodium-dev`), the natives of `json` built with `lua tools/run.lua build-native json`, and the tests run with
`LUA_PATH="/opt/lua-5.5/share/lua/5.5/?.lua;/opt/lua-5.5/share/lua/5.5/?/init.lua;;" LUA_CPATH="/opt/lua-5.5/lib/lua/5.5/?.so;;" lua tools/run.lua test postgresql`.
A PostgreSQL 16 server exists under `/usr/lib/postgresql/16/bin` (not on PATH, cannot run as root): it was initialised and started with `runuser -u postgres` in `spikes/pg` (port 54329, scram, ssl with the `packages/net` fixture cert) to run `tests/integration/server_test.lua` with `HECATE_POSTGRESQL_URL=postgresql://postgres:secretpw@127.0.0.1:54329/postgres?sslmode=disable`, `HECATE_POSTGRESQL_TLS_URL=postgresql://postgres:secretpw@localhost:54329/postgres?sslmode=require` and `HECATE_POSTGRESQL_CA_FILE=packages/net/tests/fixtures/ca.pem`. The natives of `net` were built (`build-native net`) for the TLS test.
