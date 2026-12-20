# `hecate-mysql`

> MySQL and MariaDB driver implementing the client/server protocol in Lua, reporting a descriptor of its dialect, version and capabilities.

| | |
|---|---|
| Module | `hecate.mysql` |
| Rock | `hecate-mysql` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | in progress: connection phase (handshake, `caching_sha2_password`, TLS) implemented; commands, prepared statements and the descriptor are next |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`reactor`](../reactor), [`net`](../net), [`sql`](../sql) |
| Used by | — |
| Native code | none (crypto via TLS binding) |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0014](../../docs/adr/0014-wire-protocol-drivers-in-lua.md) |
| Agent | [`pkg-mysql`](../../.claude/agents/pkg-mysql.md) |
| Repository | read-only mirror `hecate-framework/hecate-mysql`, generated from this directory (ADR 0017) |

## Responsibilities

- handshake, `caching_sha2_password`, TLS (`mysql_native_password` is unsupported: it needs SHA-1, OQ-45; the RSA public-key exchange is unsupported too, OQ-186: use TLS)
- text and binary protocols, prepared statements
- MariaDB detection and differences, reported through the descriptor (dialect, server version, capabilities) that `sql` uses to choose a translator (ADR 0026)

## Non-goals

- X Protocol

## Standards and references

- MySQL client/server protocol
- MariaDB protocol extensions

## Public API

- `hecate.mysql.packet`: the packet codec (`frame`, `lenenc_int`, `read_lenenc_int`, `lenenc_string`, `read_lenenc_string`) and `Channel`, the packets of one connection (sequence ids, reassembly of split packets, size limit).
- `hecate.mysql.messages`: handshake v10, `SSLRequest`, `HandshakeResponse41`, `OK`/`ERR`/`EOF`, `AuthSwitchRequest`; capability flags.
- `hecate.mysql.auth`: the `caching_sha2_password` scramble and the refusals of unsupported plugins.
- `hecate.mysql.Connection.establish(stream, options)` (*async*): TLS negotiation and login; `server_version`, `is_mariadb`, `connection_id`, `is_secure`, `capabilities`, `quit`, `close`.
- `hecate.mysql.errors`: `from_err` maps a server error onto `hecate.sql` (class by SQLSTATE and code, `context.kind` of integrity violations); `AuthenticationError` and `ProtocolViolationError`. A message that would quote a value names the condition only (OQ-111).
- `hecate.mysql.scripted` and `hecate.mysql.testing`: a scripted in-memory server stream and packet builders for tests.

Cryptography: SHA-256 from `luasodium` (ADR 0030), loaded on first use.

## Layout (once implemented)

```text
src/hecate/mysql/init.lua   public entry point
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/
```
