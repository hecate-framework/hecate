<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `postgresql`: protocol v3, SCRAM-SHA-256 (PBKDF2 written in Lua over the HMAC-SHA-256 of `luasodium`, measured at 4096 iterations; `md5` login unsupported: OQ-45, resolved), TLS, prepared statements, COPY, LISTEN/NOTIFY.
- status: in-progress
- lock_until: 2026-12-18T20:50:00Z
- last_update: 2026-12-18T19:20:00Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` is not merged yet, merge #324 then #331 first.
- Step 1: message codec (`messages.lua`, backend builders in `backend.lua`, scripted stream in `scripted.lua`), startup and authentication (`connection.lua`: trust, cleartext over TLS only, SCRAM-SHA-256 in `scram.lua`/`crypto.lua`; md5/GSS refused), SSLRequest negotiation, server errors by SQLSTATE (`errors.lua`). 64 unit tests (commit a770205).
- Step 2: `connect`/`Driver`, simple and extended query protocol (statement cache, drain to ReadyForQuery, plan-change retry), type codecs (`codecs.lua`), `Statement`, transactions, `ping`/`reset`, conformance suite passing on a scripted server, loopback TCP test. 116 tests.

## Next steps

1. COPY in and out (`copy_from`, `copy_to`), LISTEN/NOTIFY (`listen`, `unlisten`, `next_notification`), `cancel` (CancelRequest), pipelining (`pipeline`), with unit tests.
2. Integration tests against a real server (`tests/integration/server_test.lua`, env var `HECATE_POSTGRESQL_URL`, skipped without it).
3. README, website docs (English), CHANGELOG, benchmarks note; owner questions (OQ entries and mirror issues); examples.

## Decisions taken (and where they are recorded)

- `luasodium` is loaded lazily behind `hecate.postgresql.crypto` (ADR 0030; no hash of our own). PBKDF2 over a hand-composed HMAC (libsodium's `crypto_auth_hmacsha256` takes a 32-byte key only). Measured 7.7 ms per 4096 iterations (Lua 5.5, Linux).
- SCRAM iteration cap 1,000,000 (`scram.MAX_ITERATIONS`, option `max_scram_iterations`): the derivation blocks the reactor thread. No channel binding (`SCRAM-SHA-256-PLUS` not offered). No SASLprep of the password (the `unicode` package is not an allowed dependency): non-ASCII passwords that SASLprep would change fail to log in. To record as an open question with the other points at the last step.
- Server errors drop DETAIL, CONTEXT and the internal query, and the message of class 22 (data exception) is the condition name only (OQ-111).
- `Connection:close()` never suspends and sends no `Terminate` (a detached goodbye leaks a coroutine in `--leaks` tests); `Connection:terminate()` is the polite async close.

## Doubts and questions for the owner

- CI does not install `luasodium` (`ci.yml`, outside this package): the SCRAM and crypto tests print `SKIP` there until a step installs `luasodium` and libsodium on the three platforms (ADR 0030 "Verification" says Windows and macOS builds were not checked).

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```

Local environment of this session (not committed): `luasodium` was installed with `luarocks install luasodium` (needed `apt-get install libsodium-dev`), the natives of `json` built with `lua tools/run.lua build-native json`, and the tests run with
`LUA_PATH="/opt/lua-5.5/share/lua/5.5/?.lua;/opt/lua-5.5/share/lua/5.5/?/init.lua;;" LUA_CPATH="/opt/lua-5.5/lib/lua/5.5/?.so;;" lua tools/run.lua test postgresql`.
No PostgreSQL server in the session (`psql` only): integration tests cannot run here.
