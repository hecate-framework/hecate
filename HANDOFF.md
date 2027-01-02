<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `mongodb`: OP_MSG protocol, BSON, document mapper.
- status: in-progress
- lock_until: 2027-01-02T19:07:31Z
- last_update: 2027-01-02T17:37:31Z

## Done

- Design: [ADR 0040](docs/adr/0040-mongodb-design.md) (Proposed).
- BSON codec `hecate.mongodb.bson` with tests, example, benchmark, README and changelog (`feat(mongodb)`).
- `OP_MSG` framing, `mongodb.connect` with `hello`, `Connection:command`, `CommandError`, TLS (`feat(mongodb)`).

## Next steps

1. SCRAM-SHA-256 (`luasodium`; PR #399 adds its installation to CI and `tools/cloud/setup.sh`: reuse it once merged).
2. Client, pool, CRUD, cursors, transactions, aggregation.
3. Document mapper, change streams.
4. Integration tests against two server versions (`integration.yml`), docs (English, French), examples, benchmarks, review.

## Decisions taken (and where they are recorded)

- ADR 0040 (Proposed).
- `security` is held by another run (PR #399, ADR 0039, OQ-209); this run takes the next item.

## Doubts and questions for the owner

- The codec has had no reviewer agent yet: security review (untrusted input) and API review before the item is ticked.
- The connection has run against a scripted server only: no `mongod` in the cloud environment; the integration
  tests (step 4) are the first check against a real server, so bring them forward if a server can be installed.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
