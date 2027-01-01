# `hecate.postgresql.native`: the contract between the Rust module and the Lua layer

[ADR 0037](../../../docs/adr/0037-database-drivers-bind-rust-libraries.md): `tokio-postgres` does the protocol, login, TLS and type
decoding; this crate is the bridge; the Lua layer implements `hecate.sql`. Reuse as much as possible, write as little as possible.

## Waking the reactor (all platforms, public APIs only)

The Lua layer listens on `127.0.0.1:0` (`hecate.net.listen`). `native.open` connects **two** loopback TCP sockets to that port,
synchronously (the backlog accepts them), and `handle:ports()` returns their two local ports. The Lua layer accepts two streams,
identifies each by its peer port (any other peer is closed), then closes the listener.

- the **completion** stream receives one byte each time an operation has a result to `take`;
- the **event** stream receives one byte when the queue behind `events()` goes from empty to non-empty (notification,
  notice, connection lost): drain it all after each byte.

The Lua layer waits by reading one byte from the stream (cancellable, deadline-aware). The module never blocks the Lua thread
after `open`.

## Module functions

`native.open(config, port, constructors) -> handle`, raising only for a malformed `config`. It starts a one-worker tokio runtime and
starts connecting; the outcome is the first `take()` after a completion byte.

`config`: `host` (string; a path starting with `/` is a Unix socket directory, Unix only), `port`, `user`, `password?`, `database?`,
`application_name?`, `options?` (map of run-time parameters), `tls` (`"disable"`, `"prefer"` or `"require"`), `ca_pem?`,
`cert_pem?`, `key_pem?`, `server_name?`, `statement_cache_size`, `statement_cache_bytes`, `max_rows?`, `allow_cleartext_auth?` (default false),
`channel_binding` stays the library default (prefer). The module never reads `PG*` variables or `.pgpass`.
`"require"` means TLS with the certificate verified (ADR 0024: verification cannot be disabled); `"prefer"` uses TLS when the
server offers it. A request for a clear-text password on a connection without TLS fails with kind `"auth"`, reason
`"cleartext_refused"`, before anything is sent, unless `allow_cleartext_auth` (the library has no such setting: `src/dial.rs`
reads the server's answer, so the crate opens the sockets itself; a `CancelRequest` carries no password). Without `ca_pem` the system roots are used; a system store that cannot be read is a `"tls"` failure.

`constructors`: `null` (a value), `date(year, month, day)`, `timestamp(year, month, day, hour, minute, second, offset_minutes)`
(`second` an integer when whole, else a float), `decimal(text)`, `uuid(text)`.

## Handle

Every operation below returns nothing at once; its result comes from `take()` after one completion byte. One operation at a time,
except `pipeline`. The Lua layer holds its own lock.

| Call | `take()` result on success |
|---|---|
| (after `open`) | `{ server_version, backend_pid?, secure }` |
| `query(sql, params, count)` | a result (below). `count` is the number of parameters (`params` may hold holes: nil or `constructors.null` is SQL NULL). Statements are prepared and cached (least recently used, by number and bytes) |
| `prepare(sql)` | the number of parameters. The statement goes into the cache, so that its errors are reported now; it is run with `query` |
| `batch(sql)` | a result: several `;`-separated statements without parameters (simple query protocol; values are strings or null); the result is the last statement's. `COPY ... STDIN/STDOUT` is an `"argument"` error |
| `copy_in_start(sql)`, `copy_in_send(chunk)`, `copy_in_finish()`, `copy_in_abort()` | `true`, `true`, the row count, `true` |
| `copy_out_start(sql)`, `copy_out_read()` | `true`, a chunk (string) or `false` at the end |
| (`copy_*_start`) | a statement that is not a `COPY` with `STDIN` (in) or `STDOUT` (out) is an `"argument"` error |
| `pipeline(items)` | `items` = list of `{ sql, params, count }`; a list, in order, of `{ result }` or `{ error }` |

A **result** is `{ columns = { { name = , type = } }, tuples = { ... }, affected = n }`. A tuple is a table reachable by position
and by attribute name. `type` is the SQL name the Lua driver used (`integer`, `bigint`, `smallint`, `text`, `double precision`,
`real`, `boolean`, `timestamp with time zone`, `numeric`, `integer[]`, ...). `affected` is the row count of INSERT, UPDATE, DELETE,
MERGE and COPY, else 0.

`take()` on failure returns `nil, err`: `{ kind, message, reason?, sqlstate?, severity?, hint?, constraint?, table?, column?, schema?,
position? }`, `kind` one of `"server"`, `"connect"`, `"auth"`, `"tls"`, `"argument"`, `"protocol"`, `"closed"`. **Never** the DETAIL,
CONTEXT, internal query, a parameter or row value, or the password; a data exception (class 22) keeps only the condition's name
(OQ-111). A syntax error in a `tsquery` or `tsvector` value keeps no text either. Identifiers (names of tables, types, settings)
that the server quotes in a message are kept, even when they arrived as a parameter (`$1::regclass`). `max_rows` exceeded is `"protocol"` with `reason = "max_rows"`.

| Call | Meaning |
|---|---|
| `ports()` | the two local ports: completion, event |
| `events()` | drains: a list of `{ kind = "notification", pid, channel, payload }`, `{ kind = "notice", severity, sqlstate, message, hint }`, `{ kind = "closed" }` |
| `cancel()` | sends a CancelRequest for the running statement (best effort, never blocks Lua); returns whether one could be started. TLS as the session: a session that used TLS never sends it in clear text |
| `close()` | drops the client and the runtime; idempotent; also on garbage collection. While an operation runs it does not wait and sends a CancelRequest from a thread of its own; else it waits for the Terminate message (at most 200 ms) |

## Types

Binary results are decoded in Rust. `bool`, integers, `oid`, floats, text types, `bytea` (binary string), `numeric` (through
`rust_decimal`: about 28 digits; beyond, `NaN` or infinity is an `"argument"` error, never rounded; `constructors.decimal`),
`date`, `timestamp`, `timestamptz` (offset 0, UTC; infinity and years outside 1..9999 come back as their text),
`time`, `timetz`, `interval`, `inet`, `cidr` and the built-in ranges and multiranges (their PostgreSQL text, UTC), `uuid`,
`json`, `jsonb` (text), arrays of these (nested lists), enums and domains of these. `void` (`pg_sleep`, `pg_notify`, the advisory locks) is `""`. Any other type is an `"argument"` error naming the type and suggesting a `::text` cast.

Parameters are converted to the type the server inferred: `boolean`, integers (range checked), floats and `bytea` in binary; every
other string or number is sent in the **text** format, so that the server parses it (dates, numeric, uuid, json, arrays written
as array literals by the Lua layer).
