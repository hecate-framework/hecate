<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `mongodb`: OP_MSG protocol, BSON, document mapper.
- status: in-progress
- lock_until: 2027-01-02T14:12:06Z
- last_update: 2027-01-02T12:42:06Z

## Done

- Design: [ADR 0040](docs/adr/0040-mongodb-design.md) (Proposed).

## Next steps

1. BSON codec (`hecate.mongodb.bson`) with unit tests.
2. OP_MSG framing and a connection (`hello`, commands, errors) over `hecate.net`.
3. SCRAM-SHA-256 (`luasodium`; PR #399 adds its installation to CI and `tools/cloud/setup.sh`: reuse it once merged).
4. Client, pool, CRUD, cursors, transactions, aggregation.
5. Document mapper, change streams.
6. Integration tests against two server versions (`integration.yml`), docs (English, French), examples, benchmarks, review.

## Decisions taken (and where they are recorded)

- ADR 0040 (Proposed).
- `security` is held by another run (PR #399, ADR 0039, OQ-209); this run takes the next item.

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
