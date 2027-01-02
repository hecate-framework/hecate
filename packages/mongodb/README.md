# `hecate-mongodb`

> MongoDB driver (OP_MSG + BSON) and document mapper sharing the unit-of-work vocabulary.

| | |
|---|---|
| Module | `hecate.mongodb` |
| Rock | `hecate-mongodb` |
| Layer | Data |
| Roadmap phase | 5 |
| Status | in progress: the BSON codec, connections and the client (unauthenticated) are written; authentication, transactions, change streams and the document mapper are not |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`reactor`](../reactor), [`net`](../net) |
| Used by | — |
| Native code | none |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0014](../../docs/adr/0014-wire-protocol-drivers-in-lua.md), [ADR 0040](../../docs/adr/0040-mongodb-design.md) (Proposed) |
| Agent | [`pkg-mongodb`](../../.claude/agents/pkg-mongodb.md) |
| Repository | read-only mirror `hecate-framework/hecate-mongodb`, generated from this directory (ADR 0017) |

## Responsibilities

- BSON codec
- CRUD, aggregation, transactions, change streams
- document mapper

## Non-goals

- GridFS initially

## Standards and references

- MongoDB wire protocol (OP_MSG)
- BSON specification
- SCRAM-SHA-256

## Limits

One server: there is no discovery of a replica set, and no read preference, write concern or connection string. No
operation is retried; a connection that the server closed while it was idle fails the next operation that uses it.

## Public API

`require "hecate.mongodb"` exports `Client`, `connect`, `Connection`, `CommandError`, `PoolTimeoutError` and `bson`, the codec (`require "hecate.mongodb.bson"`). The mapping of types is that of
[ADR 0040](../../docs/adr/0040-mongodb-design.md).

| Name | Description |
|---|---|
| `mongodb.connect(options?)` | *suspends*. A connection to `host` (127.0.0.1) and `port` (27017), with `tls`, `nodelay`, `keepalive`. No authentication yet. |
| `connection:command(database, command)` | *suspends*. The reply of the server; raises `CommandError` (`context.code`, `code_name`, `command`). A command of several keys is made with `bson.document`. A cancelled or broken exchange closes the connection. |
| `connection:server_description()`, `connection:is_closed()`, `connection:close()` | The reply to `hello`; the state; closing (`<close>`). |
| `mongodb.Client(options?)` | A client of one server: the options of `connect`, `max_size` (10) and `acquire_timeout` (30 s). Connects when first needed; `close()` or `<close>`. |
| `client:database(name)`, `database:collection(name)`, `database:command(command)` | A database, a collection, and a database command on a connection of the pool (*suspends*). |
| `collection:insert_one(document)`, `insert_many(documents)` | *suspend*. The `_id`s, generated when missing; `insert_many` sends as many batches as the server needs, is not atomic and stops at the first failure. |
| `collection:find(filter?, options?)`, `find_one(filter?, options?)` | *suspend*. A cursor, or the first document. Options `projection`, `sort`, `skip`, `limit`, `batch_size` (`find_one`: the first three). |
| `collection:aggregate(pipeline, options?)`, `count(filter?)` | *suspend*. A cursor over the results of the pipeline; the number of matching documents. |
| `collection:update_one`, `update_many(filter, change, options?)`, `replace_one(filter, document, options?)` | *suspend*. `{ matched, modified, upserted_id }`; option `upsert`. A change holds update operators or is a pipeline. |
| `collection:delete_one(filter)`, `delete_many(filter)` | *suspend*. The number deleted. The filter is required. |
| `cursor:next()`, `documents()`, `all()`, `close()` | The next document; an iterator that closes the cursor when the loop ends; all of them; closing (`<close>`). |
| `bson.encode(document)` | The bytes of a document (a table with string keys). At most 16 MiB and 100 levels; raises `core.ArgumentError`. |
| `bson.decode(bytes)` | The document as a plain table; raises `core.ProtocolError` on malformed input and on the deprecated types (undefined, DBPointer, symbol, code with scope). |
| `bson.document(k1, v1, ...)` | A table whose keys are written in the order given (a command needs it). |
| `bson.array(items?)` | Marks a sequence as an array, so that it stays one when empty. |
| `bson.int64(n)` | An integer written as int64 whatever its value. |
| `bson.null`, `bson.min_key`, `bson.max_key` | The values of the same BSON types. |
| `bson.ObjectId(hex?)` | An identifier: `hex()`, `generation_time()`. |
| `bson.Binary`, `bson.DateTime`, `bson.Regex`, `bson.Timestamp`, `bson.Decimal128`, `bson.Code` | Immutable values of the types that Lua lacks. |

A decoded table keeps, aside, the order of its keys, its empty arrays and which of its integers were int64. A copy made by
the application does not carry them: its keys are then written sorted.

## Layout (once implemented)

```text
src/hecate/mongodb/init.lua   public entry point
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/
```
