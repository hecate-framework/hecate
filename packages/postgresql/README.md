# `hecate-postgresql`

> PostgreSQL driver implementing the frontend/backend protocol v3 in Lua.

| | |
|---|---|
| Module | `hecate.postgresql` |
| Rock | `hecate-postgresql` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | in progress: protocol v3 (framing, startup, TLS, trust, cleartext and SCRAM-SHA-256 login), simple and extended query protocols with a statement cache, type codecs, prepared statements, transactions, `ping`/`reset`, COPY in and out, LISTEN/NOTIFY, cancellation requests, pipelining, the `hecate.sql` driver and the conformance suite are written and tested against PostgreSQL 16; the integration matrix in CI (two major versions, three platforms) and the `db-*` end-to-end scenarios are not |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`reactor`](../reactor), [`net`](../net), [`sql`](../sql); the third-party rock `luasodium` ([ADR 0030](../../docs/adr/0030-luasodium-for-cryptography.md)) for SHA-256 and random bytes (SCRAM-SHA-256 only, loaded on first use) |
| Used by | — |
| Native code | none (cryptography from `luasodium`, a rock with its own native library) |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0014](../../docs/adr/0014-wire-protocol-drivers-in-lua.md) |
| Agent | [`pkg-postgresql`](../../.claude/agents/pkg-postgresql.md) |
| Repository | read-only mirror `hecate-framework/hecate-postgresql`, generated from this directory (ADR 0017) |

## Responsibilities

- startup, SCRAM-SHA-256, TLS
- simple and extended query protocols, prepared statements
- binary/text type codecs
- COPY
- LISTEN/NOTIFY
- cancellation requests

## Non-goals

- logical replication (later)

## Standards and references

- PostgreSQL protocol v3
- RFC 5802/7677 (SCRAM-SHA-256)

## Public API

| Name | What it is |
|---|---|
| `postgresql.connect(target, overrides?)` | Opens a session from a URL (`postgresql://user:password@host:port/database?sslmode=&application_name=&connect_timeout=`) or an options table (`ConnectOptions`: `host`, `port`, `user`, `password`, `database`, `tls`, `application_name`, `parameters`, `connect_timeout` (default 10 s), `on_notice`, `on_notification`, `logger`, `statement_cache_size` (default 256), `statement_cache_bytes` (default 5 MiB), `allow_cleartext_auth`, ...). `tls` defaults to required and verified for a host that is not local, `"prefer"` for `localhost` and the loopback addresses. Raises `sql.ConnectionError` when the server is unreachable, `AuthenticationError` when the login fails. |
| `postgresql.Driver(defaults?)` | The `hecate.sql.Driver`: `connect(target)` and `descriptor()` (`{ dialect = "postgresql", capabilities }`); what `sql.Pool` takes. |
| `Connection:query(text, parameters?)`, `:execute(...)` | Run a statement or an expression tree of `hecate.query`; `$n` or `:name` placeholders, bound never interpolated; a `sql.ResultSet`. Without parameters the simple protocol, with them the extended protocol and the statement cache. |
| `Connection:prepare(text)` | A `Statement` (`execute`, `query`, `close`) prepared on the server now. |
| `Connection:transaction(fn, options?)` | `BEGIN`/`COMMIT`/`ROLLBACK`, savepoints when nested (`hecate.sql.transaction`). |
| `Connection:pipeline(fn)` | Many statements in one write, one result or error per statement. |
| `Connection:copy_from(statement, source)`, `:copy_to(statement, sink?)` | `COPY ... FROM STDIN` and `TO STDOUT`. |
| `Connection:listen`, `:unlisten`, `:notify`, `:next_notification` | LISTEN/NOTIFY; `on_notification` or a bounded queue. |
| `postgresql.Notification`, `postgresql.Notice` | Read-only values: `pid`, `channel`, `payload`; `severity`, `sqlstate`, `message`, `hint` (the argument of `on_notice`). |
| `Connection:cancel()` | A `CancelRequest` on a new connection (TLS when the session uses it, never in clear text for an encrypted session). A call that is cancelled or whose deadline expires sends it by itself (at most 5 s), then closes the connection. |
| `Connection:ping()`, `:reset()`, `:descriptor()`, `:close()`, `:terminate()` | Liveness, restore for the pool (`ROLLBACK` then `DISCARD ALL`), dialect and server version, close without and with a `Terminate` message. |
| `Connection:parameters()`, `:parameter(name)`, `:server_version()`, `:backend_pid()`, `:transaction_status()`, `:is_secure()` | The session state: `ParameterStatus` values kept current, the transaction status of the last `ReadyForQuery`. |
| `postgresql.parse_url(url)` | The options of a URL. |
| `postgresql.codecs` | The type mapping by OID (`decode`, `encode`, `result_format`, `type_name`, `array_literal`). |
| `postgresql.AuthenticationError`, `postgresql.ProtocolViolationError` | The errors of this package; server errors are the classes of `hecate.sql` (`error_from_sqlstate`) with `context.sqlstate`. |
| `hecate.postgresql.messages`, `.scram`, `.crypto`, `.scripted`, `.backend` | The message codec, the SCRAM exchange, the cryptographic seam, and the test support (a scripted in-memory stream and the encoders of server messages). |

Guide: [Use PostgreSQL](../../website/user/en/guide/handle-real-traffic/use-postgresql.md).

## Behaviour worth knowing

- **Login.** `trust`, `scram-sha-256` (PBKDF2 in Lua over the HMAC-SHA-256 of `luasodium`, 7.7 ms per 4096 iterations, at most 100,000
  iterations accepted, no SASLprep, no channel binding) and `password` (only over TLS or with `allow_cleartext_auth`). `md5`, Kerberos,
  GSSAPI and SSPI are refused with `AuthenticationError` (`unsupported_method`): OQ-45.
- **TLS** is negotiated with `SSLRequest` and `hecate.net.tls`; the certificate is always verified (ADR 0024). The answer byte is read
  alone, before the handshake (CVE-2021-23222).
- **Drain to `ReadyForQuery`.** After a server error the driver reads on to the next `ReadyForQuery`, so the session is usable; any other
  failure (transport, cancellation of the wait, protocol violation) closes the connection.
- **Session state.** `ParameterStatus` and `NoticeResponse` are handled wherever they arrive; the session is UTF-8 with ISO dates and
  standard-conforming strings, and the driver refuses a server that does not accept the encoding.
- **Safe content (OQ-111).** An error message and its context never hold a parameter value or row data: DETAIL, CONTEXT and the internal
  query of the server are dropped, a data exception names its condition only, `copy_fail` text is fixed, and the password is never in a
  message, a context or a log field.
- **Types.** See the table in the guide; booleans, integers, floats, `bytea` and `uuid` use the binary format, the rest the text format.

## Tests

- `tests/unit`: run without a server on a scripted in-memory stream (`hecate.postgresql.scripted`) that plays the server; the conformance
  suite of `hecate.sql` runs against it. The SCRAM and crypto tests need `luasodium` and skip visibly without it.
- `tests/integration`: `server_test.lua` runs against a server named by `HECATE_POSTGRESQL_URL` (`HECATE_POSTGRESQL_TLS_URL` and
  `HECATE_POSTGRESQL_CA_FILE` for TLS, `HECATE_REQUIRE_POSTGRESQL=1` to fail instead of skip); `tcp_test.lua` runs over a loopback socket.
- `benchmarks/protocol.lua`: decoding, encoding and the key derivation (`lua tools/run.lua bench postgresql/protocol`).
- `benchmarks/bulk.lua`: large result sets and point queries against a real server (`HECATE_POSTGRESQL_URL`), next to `psql` and `pgbench`
  (libpq) when they are installed (`lua tools/run.lua bench postgresql/bulk`); `psql` and `pgbench` build no Lua values; the comparison with a libpq wrapper is `docs/spikes/OQ-193.md` (OQ-193). The
  end-to-end `db-single`, `db-multiple` and `db-updates` scenarios wait for the ORM.

## Layout

```text
src/hecate/postgresql/init.lua        public entry point
src/hecate/postgresql/connect.lua     options, URL, connect
src/hecate/postgresql/connection.lua  session: startup, exchanges, COPY, notifications, cancel, pipeline
src/hecate/postgresql/messages.lua    protocol v3 codec
src/hecate/postgresql/events.lua      Notification and Notice
src/hecate/postgresql/input.lua       received bytes, bulk decoding of DataRow
src/hecate/postgresql/scram.lua       SCRAM-SHA-256 (RFC 5802, 7677)
src/hecate/postgresql/crypto.lua      luasodium seam, PBKDF2
src/hecate/postgresql/codecs.lua      type mapping
src/hecate/postgresql/errors.lua      errors, server error mapping
tests/unit/  tests/integration/  examples/  benchmarks/
```
