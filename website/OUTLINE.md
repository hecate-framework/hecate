# Site map

Status markers: (P1) … (P5) = roadmap phase in which the page must exist. A page already
written is listed with its file in `website/user/en/`.

## Home

- Landing: what Hecate is, a 20-line example, performance numbers, Lua 5.5 badge (P3)

## Guide

One continuous learning path in seven parts (ADR 0012, amended 2026-12-01; plan in
`docs/plans/user-documentation-rewrite.md`). Files are in `website/user/en/guide/<part>/`. Pages marked (new) are written
in stage C of the plan; pages marked (planned) wait for the package they document.

1. **Discover** (`discover/`): *what is it, and what need does it answer?*
   - What hecate is and the need it answers (new, P3)
   - Key concepts: the contract, the path of a request, concurrency, problem details, configuration (new, P3)
   - The life of a request (`life-of-a-request.md`)
   - Schemas and contracts: runtime schemas, validation versus coercion versus build, the presence set and PATCH (`schemas-and-contracts.md`)
2. **Start** (`start/`): *how do I create my own project?*
   - Install hecate (`install-hecate.md`)
   - Create your first project, from an empty directory with `hecate new bookshelf` (`your-first-project.md`; the
     files come from `examples/bookshelf-first-project`)
   - Anatomy of a project (`anatomy-of-a-project.md`)
   - Everyday commands of `hecate` (`create-and-run-a-project.md`)
   - Test an application (`test-an-application.md`)
3. **Make it serious** (`make-it-serious/`): *it runs; how do I build something real?*
   - Validate input with schemas and answer errors with problem details (rewritten for the pilot, from
     `examples/bookshelf-validated`), then configure an application, log structured records, build an application with
     feature modules, serve and export the contract, before going to production
4. **Handle real traffic** (`handle-real-traffic/`)
   - Route requests, serve HTTP, filters, encode and decode JSON, handle forms and multipart, stream HTTP content, use
     the HTTP client, use the container, document your project with `hecate doc` (`document-your-project.md`)
5. **Ship it** (`ship-it/`)
   - Limits, timeouts and TLS, deliver to a server, Docker Compose (two guides), multi-process deployment and serving
6. **Concurrency and processes** (`concurrency-and-processes/`)
   - The concurrency model, concurrency, deadlines and cancellation, offload CPU-bound work, child processes
7. **Down to the network** (`down-to-the-network/`): advanced and niche
   - TCP, UDP, pipes and DNS, TLS client and server, Unicode normalisation, and the essays: the HTTP model, the
     transport model, TLS trust and security, the object model

Planned guides, placed in a part when their package lands: database (connection pools, transactions, raw SQL),
migrations, ORM, Redis, a CRUD API with PostgreSQL, packaging a library rock, migrating from FastAPI, Symfony or
Express, "Lua for hecate developers" (the language essentials the framework needs).

Maintainer site (`website/maintainer/`): Architecture and layers (`explanation/architecture-and-layers.md`) and
Measure performance (`how-to/measure-performance.md`).

## Reference (generated unless noted)

- Packages: one section per package, every public symbol (P2→)
- Landing page of the reference, listing the documented packages and the glossary (P1; `reference/index.md`)
- CLI: every command and option (P3)
- Manifest `hecate.project.lua` and lockfile (P3)
- Configuration keys: every framework key, its type, default, allowed values, environment variable and meaning (`gen-config-reference`; `reference/configuration-keys.md`)
- Error codes: every error class, its code, package, parent and `context.reason` values (`gen-error-codes`; `reference/error-codes.md`)
- Schema keywords and formats: constructors, options, emitted JSON Schema keywords, `format` values, violation codes (hand-written; `reference/schema-keywords-and-formats.md`)
- Theme tokens: every custom property of the `hecate.doc` theme a project can override, what it affects, own fonts (hand-written; `reference/theme-tokens.md`)
- Compatibility matrix: Hecate × Lua × platforms (hand-written) (P3)
- Glossary (hand-written, public version, kept in step with `docs/glossary.md`) (P2)
- Relational algebra ↔ SQL correspondence (hand-written) (P4)

## Community

- Contributing, translating, code of conduct, release policy, roadmap (P3)
