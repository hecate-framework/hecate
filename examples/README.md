# Example applications

Reference applications, tested in CI, used by tutorials.

| Example | Shows | Phase |
|---|---|---|
| `hello` | route module and controller, validation, problem details, workers, graceful shutdown, tests (OpenAPI from Phase 3) | 2 |
| `bookshelf-first-project` | what `hecate new bookshelf` writes, with a `books` resource: the project of the guide "Create your first project" | 3 |
| `bookshelf-validated` | the next stage: schema constraints, a query filter, authors, problem details (404, 409, 422), `tour/` scripts | 3 |
| `bookshelf-configured` | settings with declared keys, one file per environment, a secret, structured logging with redaction and a request id |  3 |
| `bookshelf-structured` | feature modules, controllers, services and the container, the served and exported contract |  3 |
| `bookshelf-traffic` | routes and nested resources, filters (authentication, CORS), forms and uploads, streaming, an HTTP client, the container, `hecate doc` |  3 |
| `bookshelf-shipped` | server limits and timeouts, HTTPS, workers, a Dockerfile and Compose files for the guide "Ship it" |  3 |
| `bookshelf-concurrent` | not an HTTP application: the bookshelf's background work (fork and join, select, channels, deadlines, offload, child processes) |  3 |
| `bookshelf-network` | a line protocol over TCP, a local socket and TLS, HTTP as bytes, Unicode names, classes and traits |  3 |
| `controllers` | controllers, services, container, configuration, filters | 3 |
| `crud` | PostgreSQL, MySQL or MariaDB (SQLite when its driver lands), ORM, migrations, transactions, pagination; tested against every server by `integration.yml` | 4 |
| `concurrency` | fork/join, select, deadlines, channels, external HTTP calls | 3 |
| `auth` | bearer tokens, JWT, policies | 5 |
| `realtime` | Redis publish/subscribe, WebSocket | 5 |

From Phase 3 on, each example is a complete Hecate project (`hecate.project.lua`, `tests/`) and
must pass `hecate test` and `hecate contract lint` in CI. Until the `cli`, `test` and `openapi`
packages exist (Phase 3), an example is a plain Lua program run with `lua main.lua` and tested by
the repository harness: `lua tools/run.lua test examples/<name>`. The `bookshelf-*` examples (one directory per stage of the guide) continue one another; the guide on the website includes their files verbatim, and they are plain Hecate projects (`hecate test`, `hecate run tour/violations.lua`). CI runs `hello` on Linux, macOS
and Windows whenever the kernel or the example changes (the build of the documentation site of `hello`, `tests/docs_build_test.lua`, also whenever `doc` or the site of the example changes). `hello` is now a project (`hecate.project.lua`, OpenAPI contract): `tools/tests/cli_e2e_test.lua` runs `hecate test` and
`hecate contract lint` on it with the built executable, on the three platforms.
