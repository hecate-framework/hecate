# 0040 — Design of the `mongodb` package

- **Status:** Proposed
- **Date:** 2027-01-02
- **Deciders:** project owner
- **Packages:** mongodb
- **Related:** [ADR 0014](0014-wire-protocol-drivers-in-lua.md), [ADR 0018](0018-error-signalling.md),
  [ADR 0030](0030-luasodium-for-cryptography.md), OQ-45, [data-access.md](../architecture/data-access.md)

## Context

ADR 0014 has the MongoDB driver implement OP_MSG and BSON in Lua over `hecate.net`. Three things are not decided anywhere and
shape the public interface:

- BSON documents are **ordered** (a command is recognised by its first key; sort and index specifications and the equality of
  embedded documents depend on the order), while a Lua table is not.
- BSON has types that Lua lacks (ObjectId, binary, datetime, 32-bit and 64-bit integers, null), and the package invariant
  requires that a document read and written back keeps them.
- `mongodb` may depend on `core`, `reactor` and `net` only, so it cannot reuse the markers of `json` or the values of `query`.

## Options considered

1. **A document class** (`doc:get("name")`), which keeps the order. Faithful, but every read of a result goes through methods,
   unlike the results of the other drivers, which are plain tables.
2. **Plain tables, with the order kept aside** in a weak side table of the codec. Reads are ordinary (`user.name`); the order,
   the empty arrays and the 64-bit width survive a round trip. A copy of a table loses what is kept aside.
3. **Plain tables, order ignored**, with sorted keys. Simple, but commands could not be written and a read followed by a
   replacement would reorder the stored document.

For integers read as 64-bit whose value fits in 32 bits: a wrapper object (faithful, hostile to arithmetic), a plain integer that
becomes 32-bit when written back (changes the stored type), or a plain integer with the width kept aside (option 2's table).

## Decision

Option 2.

### BSON values

| BSON type | Lua value read | Lua value written |
|---|---|---|
| double | float | float |
| string | string | string that is valid UTF-8 |
| document | table | table with string keys, or an empty table |
| array | table with keys `1..n` | table with keys `1..n`, or `bson.array()` for an empty one |
| int32 | integer | integer in the 32-bit range |
| int64 | integer | integer outside the 32-bit range, `bson.int64(n)`, or a field read as int64 |
| boolean, null | boolean, `bson.null` | the same |
| binary | `bson.Binary` | the same |
| ObjectId, UTC datetime | `bson.ObjectId`, `bson.DateTime` | the same |
| regex, timestamp, decimal128 | `bson.Regex`, `bson.Timestamp`, `bson.Decimal128` (the 16 bytes, not converted) | the same |
| JavaScript code, min key, max key | `bson.Code`, `bson.min_key`, `bson.max_key` | the same |
| undefined, DBPointer, symbol, code with scope | refused (`hecate.core.ProtocolError`) | never written |

- The wrapper values are immutable `value_class` instances.
- `bson.document(k1, v1, k2, v2, ...)` returns a plain table whose keys are written in the order given. A decoded document keeps
  the order read. Keys added afterwards are written after the recorded ones, sorted (`<`, the byte order in the C locale); so are all the keys of a table that
  the codec did not make. The output is therefore deterministic.
- A key is a UTF-8 string without a zero byte. A duplicated key in a received document is a protocol error.
- Bounds: 16 MiB per document and 100 levels of nesting (the limits of the server), checked in both directions, and every
  length received is checked against the bytes actually present.
- Refusals of a value to write raise `hecate.core.ArgumentError`; malformed input raises `hecate.core.ProtocolError`. Neither
  message quotes a value.

### Client (outline, detailed when written)

- Protocol: `OP_MSG` only, including the `hello` handshake; no legacy opcodes. Servers: the two latest major versions
  (ADR 0014).
- Authentication: SCRAM-SHA-256 only, with `luasodium` called directly (ADR 0030, OQ-45). TLS through `hecate.net`.
- A client holds a bounded pool of connections; cursors and sessions are `<close>` objects.
- The document mapper and change streams come after the client and transactions.
- The client is `Client` > `Database` > `Collection`, with the operation names of MongoDB (`insert_one`, `find`, ...). Writes
  raise `CommandError` for write errors and write concern errors, not only for a refused command. Nothing is retried.
- A write that could lose data by omission is refused: a deletion or an update without a filter, and an update that holds no
  update operator (`replace_one` replaces).
- `insert_many` sends its documents in a section of kind 1 (the message limit of the server, not the document limit, bounds
  a batch). It is the only use of that section.

## Consequences

- Results read like those of the other drivers; commands and specifications need `bson.document` when they have several keys and
  their order matters.
- A table copied by the application (`for k, v in pairs(doc)`) loses the order, the empty-array mark and the 64-bit width. The
  guide must say so.
- A collection holding one of the four deprecated types cannot be read through the driver.

## Verification

Unit tests of the codec, including the examples of the BSON specification and a round trip of generated documents; integration
tests against two server versions.
