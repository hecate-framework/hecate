<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `mongodb`: OP_MSG protocol, BSON, document mapper.
- status: in-progress
- lock_until: 2027-01-02T19:40:14Z
- last_update: 2027-01-02T17:46:23Z

## Done

- Design: [ADR 0040](docs/adr/0040-mongodb-design.md) (Proposed).
- BSON codec `hecate.mongodb.bson` with tests, example, benchmark, README and changelog (`feat(mongodb)`).
- `OP_MSG` framing, `mongodb.connect` with `hello`, `Connection:command`, `CommandError`, TLS (`feat(mongodb)`).
- `mongodb.Client` with its pool, CRUD, cursors, aggregation; integration tests (passed locally against 8.0 and 9.0)
  and the `mongodb` job of `integration.yml` (`feat(mongodb)`).

## Next steps

1. SCRAM-SHA-256 (`luasodium`; PR #399 adds its installation to CI and `tools/cloud/setup.sh`: reuse it once merged).
2. Sessions and transactions (they need a replica set in `integration.yml`).
3. Document mapper, change streams.
4. Docs (website guide and reference, English and French), tested example of the client, benchmark, API and security
   review before the item is ticked.

## Decisions taken (and where they are recorded)

- ADR 0040 (Proposed).
- `security` is held by another run (PR #399, ADR 0039, OQ-209); this run takes the next item.

## Doubts and questions for the owner

- The codec has had no reviewer agent yet: security review (untrusted input) and API review before the item is ticked.
- Docker runs in the cloud session once `dockerd` is started, and `mongo:8.0` and `9.0` can be pulled. Run the
  integration tests with `HECATE_MONGODB_PORT=27017`.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
