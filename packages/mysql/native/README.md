# `hecate.mysql.native`: the contract between the Rust module and the Lua layer

[ADR 0037](../../../docs/adr/0037-database-drivers-bind-rust-libraries.md): `sqlx` does the protocol, login, TLS and the
statement cache; this crate is the bridge and builds the results; the Lua layer implements `hecate.sql`. The crate shares
no code with `hecate.postgresql.native`, by design (ADR 0037).

## Waking the reactor (all platforms, public APIs only)

The Lua layer listens on `127.0.0.1:0` (`hecate.net.listen`). `native.open` connects one loopback TCP socket to that port,
synchronously (the backlog accepts it), and `handle:port()` returns its local port. The Lua layer accepts the stream whose
peer port it is (any other peer is closed), then closes the listener. The stream receives one byte each time an operation
has a result to `take`; reading it is cancellable and deadline-aware. The module never blocks the Lua thread after `open`.

## Module functions

`native.open(config, port, constructors) -> handle`, raising only for a malformed `config`. It starts a one-worker tokio
runtime and starts connecting; the outcome is the first `take()` after a completion byte.

`config`: `host` (a path starting with `/` is a Unix socket), `port`, `user`, `password?`, `database?`, `tls`
(`"disable"`, `"prefer"`: encrypted when the server offers it, **not verified**; `"require"`: certificate and name
verified), `ca_pem?`, `cert_pem?`, `key_pem?`, `server_name?`, `statement_cache_size`, `max_rows?`.

The session is in UTC and `utf8mb4`. The library's `PIPES_AS_CONCAT`, `NO_ENGINE_SUBSTITUTION`, `FOUND_ROWS` defaults are
turned off, and `sql_mode` is put back to the server's after login (the library asks for `IGNORE_SPACE`).

`constructors`: `null` (a value), `date(year, month, day)`, `timestamp(year, month, day, hour, minute, second,
offset_minutes)` (`second` an integer when whole, else a float), `decimal(text)`.

## Handle

Each operation returns nothing at once; its result comes from `take()` after one completion byte. One operation at a time.

| Call | `take()` result on success |
|---|---|
| (after `open`) | `{ server_version, connection_id, secure }` |
| `query(sql, params, count)` | a result (below). `count` is the number of parameters (`params` may hold holes: nil or `constructors.null` is NULL). One statement, prepared and cached; a `count` that is not the statement's is `"argument"`; a statement the server cannot prepare (error 1295) goes by the text protocol |
| `batch(sql)` | a result: `;`-separated statements in the text protocol, for constant statements of the Lua layer |
| `prepare(sql)` | the number of parameters. The statement goes into the cache, so that its errors are reported now |

A **result** is `{ columns = { { name = , type = } }, tuples = { ... }, affected = n, last_insert_id? }`. A tuple is a
table reachable by position and by name. Of several result sets (`CALL`) the last is kept.

`take()` on failure returns `nil, { kind, message, reason?, number?, sqlstate? }`, `kind` one of `"server"`,
`"connect"`, `"auth"`, `"tls"`, `"argument"`, `"protocol"`, `"closed"`. The message of a server error is the server's: the
Lua layer replaces the ones that quote a value (OQ-111). Messages of the library about the protocol are not passed on.

| Call | Meaning |
|---|---|
| `port()` | the local port of the completion socket |
| `cancel()` | sends `KILL QUERY` from a session of its own (best effort, at most 5 s, never blocks Lua); returns whether one could be started |
| `close()` | says goodbye and stops the runtime; idempotent; also on garbage collection. While an operation runs it does not wait and sends `KILL QUERY` from a thread of its own |

## Values

Integers (`BIGINT UNSIGNED` beyond 2^63-1 through `decimal`), `FLOAT`, `DOUBLE`, `DECIMAL` (`decimal`), `DATE`,
`DATETIME`, `TIMESTAMP` (`date`, `timestamp`; a date that does not exist stays text), `TIME` (text), everything else a
string of the bytes. Parameters: nil, boolean, integer, finite float, string (bound as text when it is UTF-8, else as
bytes).
