# Roadmap

Phases are sequential; items inside a phase can proceed in parallel when their
dependencies allow. Each phase ends with explicit exit criteria. Tick items as they land.

Versions: Phases 0–2 produce no release. Phase 3 ends with `0.1.0` (alpha), Phase 4 with
`0.2.0`. All packages share one version ([ADR 0005](adr/0005-single-brand-monorepo-lockstep-versioning.md)).

Status (2027-01-01): Phases 0 to 4 are done and their gates are ticked (the latest report is
[reviews/phase-4.md](reviews/phase-4.md)). `0.1.0` was released on 2026-12-15. The data-access packages of Phase 4 ship
with `0.2.0`, whose release has not been prepared yet.

## Phase gates

Every phase ends with a **gate** item, so that no phase is left with holes before the next one starts
(no "Swiss cheese"). The relay takes a gate only when every other item of its phase is ticked, and it starts no
item of phase N+1 while the gate of phase N is unticked. A gate is a verification, not new development; it
produces a report, `docs/reviews/phase-<N>.md`, and checks the five points below:

1. **Completeness.** Every ticked item of the phase is delivered as the item says: the code exists, the public
   API is annotated, the tests and documentation required by the definition of done in `CLAUDE.md` exist
   (package README status, website reference, `CHANGELOG.md`, benchmarks of hot paths), every public function of the phase
   carries its complexity block ([ADR 0035](adr/0035-complexity-annotation.md)), and nothing is a stub, a
   `TODO`, dead code or a silent deviation from the specification.
2. **It works.** From a clean checkout, the full check catalogue (`lua tools/run.lua --list`), the native
   builds, the tests of every package and the examples and benchmark scenarios of the phase pass, and the CI
   workflows are green on the three platforms (Windows excepted where the owner has said so). The exit criteria of the
   phase are demonstrated, not assumed.
   The code examples of the phase (`packages/*/examples/`, `examples/`, and the Lua blocks of the website) follow the
   two example rules (owner request, 2026-11-12), checked by `check-examples` and by the examples tests, and read
   by the gate: (a) no line that holds a comment is longer than 80 characters, indentation and the code before the
   comment included (code lines may be longer, but are not broken unnaturally to fit), unless the line just above
   carries an explicit exception marker; (b) what a line makes the reader see (printed output, log lines) is written
   in a `-- Prints:` block directly under that line, never gathered at the end of the example.
3. **Coherence.** Code, ADRs, specifications, package READMEs, the glossary, the roadmap, `docs/open-questions.md`,
   the website (English and French), the catalogue in `automation.md`, `llms.txt`, `README.md` and `CLAUDE.md` say
   the same thing, and nothing says a thing that is not true.
4. **Safe content (OQ-111).** What the packages of the phase put in error messages, log records, problem details
   and generated documentation is audited (CWE-532): no secret, no credential, no offending input value and no
   personal data, and every field that can carry one is either redacted by name (`log.DEFAULT_REDACT`) or documented
   as never logged. The audit greps the messages and `logger:*` calls of the packages of the phase, runs the canary
   test (a canary secret is put through an error, a log field and a configuration value, and the output is searched
   for it) and lists what it checked in the report; it also checks the production checklist page
   (`website/user/en/how-to/`) against what the phase added.
5. **Open questions.** The questions of `docs/open-questions.md` that block the next phase, or that the phase made
   stale, are listed in the report with their context and a recommendation; an issue labelled `needs-decision`
   asks the owner. The relay never decides them.

**Triage of minor findings (owner instruction, 2026-11-01).** The relay triages the minor findings of a gate (reviewer
agents, coherence audit) itself and does not put them to the owner. For each, it asks: *does this minor belong to an item
that must be resolved by the end of this gate?* That is, is it a defect of something the phase delivered (a bug, a
missing check, a missing test, a security weakness, a stale or false statement)? If yes, it is fixed directly in the
gate's pull request, test first. If no (it cannot be judged without a measurement or the work of a later phase, such as
a performance finding, or it is a deliberate limit), it is deferred: written into the roadmap item of the later phase that
will handle it, with a pointer to the review row and what to check, or recorded as a known limitation in
`docs/open-questions.md`, so that it is not forgotten. Each row of the review report carries its disposition (fixed with
the commit, or deferred to which item). Owner decisions stay the owner's: an Accepted ADR is never edited, a choice that
nothing decides is made conservatively and recorded in `docs/open-questions.md` for confirmation.

A gap found becomes a new unticked roadmap item placed before the gate (or a fix inside the gate's pull request
when it is small). The gate is ticked only when the report shows no open gap and every open question it listed
has an owner decision or an explicit, recorded deferral.

## Phase 0 — Groundwork

Goal: a repository where code can be written, checked and tested on three platforms.

Sessions run in Claude Code cloud sessions (Linux). The first deliverable is therefore a
minimal `ci.yml` matrix (ubuntu, macos, windows) so that spikes and scripts can be
verified on macOS and Windows through pull requests.

- [x] Spike: confirm luv builds and passes its tests against Lua 5.5 on Linux, macOS,
      Windows (resolves OQ-1).
- [x] Spike: confirm LuaRocks 3.x supports Lua 5.5 with project-local trees and
      lockfiles; document the exact commands (OQ-2).
- [x] Spike: assess LuaLS and StyLua support for Lua 5.5 syntax (`global`, named
      varargs) (OQ-3).
- [x] Spikes OQ-4 (TLS: OpenSSL 3, mbedTLS, luaossl, lua-openssl), OQ-5 (JSON: yyjson
      binding, lua-cjson, own codec) and OQ-6 (HTTP/1.1 parser: llhttp, Lua parser):
      build on Lua 5.5 on three platforms, benchmarks, licences, maintenance. Each
      report ends with a recommendation **submitted to the owner**; no implementation
      depending on them starts before the owner decides.
- [x] Replace `tools/cloud/setup.sh` with the pinned bootstrap; update the cloud
      environment accordingly.
- [x] Contributor bootstrap: a script that builds Lua 5.5 + LuaRocks into
      `.hecate/toolchain/` for working on this repository (temporary until the CLI
      exists).
- [x] Monorepo tooling: per-package rockspecs, a root task runner, formatter, linter,
      LuaLS configuration (`.luarc.json`), test runner bootstrap (temporary harness
      until `hecate.test` exists, see ADR 0008).
- [x] CI: GitHub Actions matrix `{ubuntu, macos, windows} × Lua 5.5`, C toolchains
      (sanitizers on Linux moved to the Phase 1 `native.yml` item, delivered there).
- [x] `tools/run.lua` task runner and the Phase 0 tasks of the catalogue in
      [automation.md](architecture/automation.md) (format, lint, typecheck,
      check-lua-constructs, check-boundaries, check-glossary, check-versions,
      check-rockspecs, check-package-structure, check-adr-index, check-changelog,
      check-links, test, affected, matrix, new-package, gen-catalogue,
      gen-dependency-graph, gen-llms-txt).
- [x] Git hooks (`tools/hooks`).
- [x] Workflow `ci.yml` (affected packages × three platforms) calling only `tools/` tasks.
- [x] Repository settings: branch protection, labels, secrets (automation.md §3).
- [x] Settle the global-declaration idiom and formatter choice; update
      coding-standards.md (OQ-3).
- [x] Fill the "Commands" section of `CLAUDE.md`.

- [x] **Phase 0 gate**: verification of the phase, as described in [Phase gates](#phase-gates).

Exit: CI is green on all three platforms with a trivial test in every package skeleton.

## Phase 1 — Core and runtime

- [x] `core`: object model (classes, traits, interfaces, conformance), error hierarchy,
      enumerations, compatibility shims ([object-model.md](architecture/object-model.md)).
- [x] `reactor`: reactor over luv, scheduler, futures, `fork`/`join`/`select`,
      deadlines, scopes and cancellation, channels, semaphores, mutexes, monitors,
      timers, signals ([concurrency.md](architecture/concurrency.md)).
- [x] Website skeleton in `website/en` with the Hecate visual identity (`brand/` of the
      organisation `.github` repository): layout, navigation, theme, reference pages for
      `core`, `reactor` and `net`. Owner priority: docs ship before the first usable
      framework version. Delivered: the site builds from `hecate.doc` (generated reference,
      strict link check), `website.yml` builds it on pull requests and deploys it to GitHub
      Pages from `main` (Settings > Pages > Source = GitHub Actions), hand-written how-to
      guides and explanations for `net` and the `reactor` primitives, the public glossary,
      the French translation of those pages (16 pages; terminology in
      `website/user/fr/glossary-terms.md`), and `check-docs-examples` (code blocks equal their
      tested example files). Still to come, in their own items: tutorials and the other
      packages' guides as the packages land, the translation status check, `hecate doc` for
      user projects, and the `doc` item below.
- [x] `net`: TCP/UDP streams, DNS, buffered readers/writers, TLS (after OQ-4). Micro-benchmarks of its hot paths (`read-until`, `buffered-writer`, `tls-throughput`) landed with the harness item below.
- [x] `json`: codec (after OQ-5). Lua API, yyjson decoder (C), `serde_json` encoder (Rust, OQ-52), corpus and fuzz tests, `bench json`, examples and how-to; native modules built and tested on Linux, macOS and Windows in CI. The native modules in the rockspec and the binary rocks come with release automation (Phase 3). The network benchmark scenarios wait for the harness item below; the micro-benchmark `packages/json/benchmarks/codec.lua` runs with `lua tools/run.lua bench json` and its numbers are measured and published by the owner on dedicated hardware (benchmarks/README.md). Hostile-input costs are open in OQ-54.
- [x] `json` follow-up: remove the pure-Lua backend (OQ-53, closed 2026-10-25): encode failures and `rfc8785` produced by the Rust encoder, no case of the decoder delegated, the oracle replaced by fixtures and property tests, both native modules required at run time everywhere (CI builds them for every package that depends on `json`).
- [x] `doc` (minimal) and the reference generator, **pulled forward from Phase 3** (owner
      decision of 2026-10-13, ADR 0012, Accepted, OQ-11): site build from Markdown and the LuaLS export (`---@class` on every module
      table, `---@param name type description`), generated reference pages for `core` and
      `reactor`, the website built by it in CI. Depends on `json` (the export) and on
      `reactor` (file system, OQ-33), both accepted as dependencies of `doc`; the
      third-party dependencies of ADR 0022 (Accepted) are integrated first.
      Replaces the "website skeleton" item above as the way the site is built; OpenAPI
      reference, versioned documentation, runnable examples and `hecate doc build` for user
      projects stay in Phase 3. Native module (Rust: comrak, syntect) and its
      binary rocks per platform come with release automation (Phase 3, ADR 0021, OQ-41); Lua 5.5
      `global` highlighting (syntect plain variable) and cosmetic code-label cleanups are follow-ups.
- [x] `doc` theme, mobile navigation (owner report, 2026-10-20): the sidebar menu that browses
      the guides, the reference and the other sections cannot be scrolled on mobile devices.
      Fix it in the theme (a long menu scrolls inside its own container, the page behind it
      does not), and add a check on a narrow viewport (a browser test or a documented manual
      check in `docs/architecture/documentation.md`) so that it is not forgotten again.
- [x] `log`: structured logging, RFC 5424 severities, per-scope context (explicit through
      `Logger:with_context`; the implicit propagation across `fork` and `detach` is the next item).
- [x] `reactor` follow-up: ambient context, `reactor.with_ambient(key, value, fn)` and
      `reactor.ambient(key)` ([ADR 0025](adr/0025-ambient-context.md), OQ-55): specify it in
      `concurrency.md`, implement it, test inheritance across `fork`, `detach`, `scope`,
      cancellation and the virtual clock; then give `log` a default context provider and a test
      that a record logged by a forked computation carries the bound context. Needed before
      `kernel` binds the request id.
- [x] Benchmarks harness and first scenario (TCP echo); `benchmarks.yml`. Delivered: `benchmarks/scenarios/tcp-echo`, `benchmarks/run.lua`, `benchmarks/compare.lua`, `bench <scenario> [--compare=ref]`. The Lua load generator replaces `wrk2`/`oha` (no dependency); Micro-benchmarks added for `net` (`read-until`, `buffered-writer`, `tls-throughput`) and `reactor` (`scheduler`). The baseline numbers are measured by the owner on dedicated hardware, and the Phase 1 exit criterion (10 000 concurrent connections on Linux and macOS) is verified on Linux and macOS by the scenario; the ADR 0023 accept-spread scenario is the follow-up below (Windows is not a benchmark target, see the vision).
- [x] Benchmarks follow-up: add the multi-process accept-spread scenario of [ADR 0023](adr/0023-multi-process-serving.md) (connections per second and worker spread per strategy), and publish the first baseline measured by the owner. Delivered: `benchmarks/scenarios/accept-spread` (`round_robin`; `reuseport` reported as skipped until OQ-43); baseline measured by the owner on 2026-10-27 at `c75e403` (Ubuntu 24.04 virtual machine on an Intel Core Ultra 7 155H, `round_robin` with 8 workers, 5 000 connections/s for 20 s, 3 invocations of 5 rounds: about 4 980 connections/s, 0 errors, spread 1.00, latency p50 about 1.1 ms and p99 about 185 ms; host noise 1.056 to 1.071, slightly above the 1.05 target), details in the comment on pull request #40; `reuseport` has no baseline until OQ-43. Windows is **not** a benchmark target (owner decision, 2026-10-25: Linux is the only production target, [vision](vision.md)): the network scenarios run on Linux and macOS, and the runner keeps its POSIX shell, `taskset` and `kill`.
- [x] Pin every third-party action of the existing workflows by commit SHA (owner request,
      2026-10-18; [automation.md](architecture/automation.md)); Dependabot keeps them current.
- [x] Workflows `native.yml`, `security.yml`, `nightly.yml`; tasks `sanitize`, `fuzz`,
      `leaks`, `coverage`, `bench`, `check-licenses` (`security.yml`: `cargo audit`,
      `cargo deny`, CodeQL, dependency review, Scorecard).
- [x] `json` follow-up: libFuzzer C targets for the native code of `json`
      (`csrc/native.c`), run by the `fuzz` task and `nightly.yml` (coding-standards.md;
      the `sanitize` task already covers its ASan and UBSan build).
- [x] `reactor` follow-up (owner decisions of 2026-10-27, OQ-23, OQ-26): `reactor.shield(limit, fn, ...)` with its own deadline, so that cleanup can suspend while its scope is cancelled and a stuck peer cannot block shutdown (the deadline argument is required, no default decided); an `on_unobserved_failure` hook (`Reactor` option) for failed detached computations, which `kernel` binds to `log`; `core.IoError` as a base class that `reactor.IoError` extends (`TransportError` stays a sibling). `BufferedWriter:close` flushing under the shield (OQ-29) moves to the `net` follow-up below.
- [x] `net` follow-up (owner decisions of 2026-10-27, OQ-47): `BufferedWriter:close` flushes under `reactor.shield` with its own deadline (OQ-23, OQ-29; choose the default and record it); create a Unix socket inside a `0700` directory (or equivalent) instead of binding then calling `chmod`; `net.listen` binds every resolved address (supersedes OQ-32 point 3); a CRL option for client certificates, and the limit documented until then; separate handshake defaults (10 seconds for `tls.connect` and `connect_tls`, 60 seconds for `tls.accept`, both editable); keep `max_message` editable; a benchmark of the `BufferedWriter` capacity against the 4 KiB default of Go's `bufio` and other frameworks. Also Happy Eyeballs (RFC 8305) in `net.connect` (OQ-32 (2), owner decision of 2026-10-27): the next address is tried after about 250 ms in parallel, the first success wins and the others are cancelled. Delivered: every part, with three conservative choices for the owner to confirm (the `close_timeout` default of 5 seconds, the skipping of an unbindable address by `net.listen`, the PEM form of `client_crl_pem`), recorded in OQ-29, OQ-32 and OQ-47; the capacity benchmark is done (`net/buffered-writer`) and the owner chose 16 KiB as the default (2026-11-01).
- [x] **Phase 1 gate**: verification of the phase, as described in [Phase gates](#phase-gates). Open
      questions to put to the owner before Phase 2: OQ-50, OQ-47, OQ-23, OQ-24, OQ-26 (1) and OQ-22. Delivered:
      [report](reviews/phase-1.md): completeness, behaviour, coherence audit (104 findings), the six questions decided by the
      owner, the two follow-up items, the 40 minor findings triaged (31 fixed, the rest deferred into named items),
      and a reviewer wave on the new code and the files nobody had read (security, cross-platform, native code,
      `reactor`, `net`); CI green on the three platforms at the final head. The deferrals are carried by the Phase 2
      benchmarks and `http` items, the Phase 3 `doc` and website items, OQ-65 and OQ-66.

Exit: an echo server handles 10 000 concurrent connections on Linux and macOS (Windows is not a
benchmark target, owner decision of 2026-10-25); structured
concurrency test suite passes; benchmark baseline recorded.

## Phase 2 — HTTP and framework kernel

- [x] `http`: HTTP/1.1 server (llhttp, OQ-6) and client, message model, streaming,
      keep-alive, limits. **Carries three findings deferred from the Phase 1 gate review** (security review,
      [report](reviews/phase-1.md)): (1) map `reactor.TransportError` to a generic RFC 9457 `detail` and never
      forward `context.attempts` or resolved addresses to a client (the `net.connect` error lists every resolved
      address with its errno), with a test; (2) the server owns a limit on concurrent TLS handshakes and runs
      `tls.accept` in a forked computation per connection (a silent client holds a handshake for up to 60 s), and
      bounds the bytes read during a handshake; (3) a production listener passes a numeric address (`net.listen` on
      a name binds every address the resolver lists): decide the default of the `listen` setting and document it.
      **Also carries two items of the llhttp binding review (step 2b)**: (4) the server answers 400 to an HTTP/1.1
      request without exactly one `Host` field (RFC 9112 section 3.2; the parser only exposes the fields); (5) the
      server calls `Parser:close()` when a connection ends, and feeds the parser chunks no larger than its read buffer
      (`feed` returns every event of the chunk in one list).
- [x] `router`: radix tree, URI template subset, 404/405, reverse routing. **Also:** percent-decode each path segment (so `%2F` is not a separator) and resolve dot segments: `request.path` of `http` is raw (OQ-75).
- [x] `schema`: refinement types, composition, coercion, validation with JSON Pointer
      error paths, JSON Schema 2020-12 emission. Decisions OQ-50 and OQ-85 to OQ-97 (OQ-98 lists the choices still to confirm); review and
      fixes in [the review](reviews/schema-review-package.md).
- [x] `container`: IoC container, lifetimes, cycle detection at boot; write its specification section in `docs/architecture/` (OQ-62).
- [x] `config`: layered configuration validated by schemas; write its specification section in `docs/architecture/`, including the logging keys (OQ-62) and the `limits.max_depth` key that lowers the nesting depth of `json` and `schema` together (OQ-92).
- [x] `kernel`: application, modules, controllers, route modules, filters, problem
      details, lifecycle, multi-process workers, graceful shutdown. **Also (from the `schema` review, OQ-98 item 7):** settle how a route names the schema of its response (`docs/developer-experience.md` shows `Class.representation` and an implicit represent; `schema` offers `schema.of(Class):represent(instance)`). **First step (from the `http` reviews):** split
      `packages/http` `server.lua` (options, response writer, connection) and `client.lua` (pool, redirect) with no API
      change; build the in-process dispatch seam (OQ-78, with OQ-76 a), the `on_response` hook (OQ-81) remove the JSON fallback of `Server` for a table (OQ-76 a: an error, a generic 500 and a log entry; OQ-80 decided: no `http.json` or `http.text`) and build the default
      logger of OQ-79 (`log.default()`, console sink on the standard error stream, used by `http` when no `logger` is given, and by `schema` through `package.loaded` when `hecate.log` is already loaded, OQ-86); narrow the type of `Request.content`. **Also (from the `config` item, OQ-101):** (a) add a lowering-only `json.set_max_depth(n)` (it refuses a value above `json.MAX_DEPTH_CEILING` and the value is readable back through `json.DEFAULT_MAX_DEPTH`) and make `schema` read it instead of its constant, then apply `limits.max_depth` (OQ-92); (b) apply the logging keys when building the default logger; (c) pass `hecate.log.Secret` as the `wrap_secret` option of `config.load`.
      **Also (owner decisions of 2026-11-09):** (d) the default logger is built with `log.DEFAULT_REDACT` plus the names of `logging.redact` (OQ-111); (e) the route's response schema is named with `schema.of(Class)` (or any schema), and the kernel itself calls `represent` then encodes (OQ-98 item 7); (f) `Response` content is `string|function|nil` in `http` (the constructor refuses a table), so the kernel gets a helper to answer with a status and a value, for example `hecate.respond(201, user)`, which represents and encodes it by content negotiation; (g) once the kernel has read and validated the content of a request (`Request.content` holds the validated value), `request:stream_content()` and `read_content()` raise a clear `ContentError` ("content already validated and consumed") instead of returning nothing; a route without a body schema keeps the stream untouched. **Also (OQ-112, owner decisions of 2026-11-09):** (h) the configuration key `errors.expose_details` (boolean, default `false`; `true` in the generated `config/development.lua` and `config/test.lua`) makes a 422 entry carry its message and a 500 carry the extension member `debug` (error class, message, traceback), and the kernel logs a `warning` at boot when it is true in the environment `production`; (j) the controller class field `routes = { spec, ... }` (OQ-113 (1)), next to `Controller.route(Class, spec)`, read by `Controller.entries` after `Controller.route` declarations, with its documented limitation (errors surface at boot, not at the line); (k) the options of a route module `hecate.routes(name, { prefix, filters })` (OQ-113 (8)): the `filters` are per-route defaults replaced by the `filters` of a route, the controller `filters` stay a controller-level layer; (l) the configuration key `requests.inputs` (`lax` or `strict`, default `strict`; `lax` in the generated `config/development.lua` and `config/test.lua`) bound to the `inputs` option of the dispatcher (OQ-114 (8)); (m) the rolling reload of the multi-process workers on `SIGHUP` ([ADR 0023](adr/0023-multi-process-serving.md): the primary replaces its workers one at a time with workers running the new code while the old ones drain; OQ-115 (4)), built with the workers; (n) OQ-115: remove the `signals` list option of `Application` (the set is fixed, `signals = false` stays as an opt-out), make a second `sigint` or `sigterm` force the stop, and declare the configuration key `server.grace_timeout` (`config`) bound to `grace_timeout`, with a low value in the generated `config/development.lua` and `config/test.lua`; (i) the problem classes `hecate.problem.*` with `hecate.problem.define`, returnable by an action and raisable from any layer (the guard maps a raised one), referenced by `responses` for the contract and the OpenAPI components.
      **Deferred from this item (owner decisions of 2026-11-11):** the request id bound through the ambient context (`reactor.with_ambient`, `log.bind`; ADR 0025); the binding of `on_unobserved_failure` to `log` (a helper that returns the reactor options belongs to the CLI, Phase 3); the counters of the control protocol (ADR 0023, Decision 5); and the conformance of `reuseport` on three platforms, which waits for luv support (OQ-43). **Also deferred to the Phase 3 CLI:** the generated `config/development.lua` and `config/test.lua` must set `errors.expose_details = true`, `requests.inputs = "lax"` and a low `server.grace_timeout` (2 s, to confirm); `responses.validate` stays a candidate configuration key (OQ-117).
- [x] Example: `examples/hello` (JSON API with validation). Delivered: a controller and a route module through the
      meta-module `hecate`, path and content validation, `422` problem details (RFC 9457) with `source`, `201` through
      `hecate.respond`, run by `lua main.lua` with `HELLO_WORKERS` processes; tests in process and with two workers
      (`round_robin`), including a request in flight answered during the graceful shutdown; CI runs it on Linux, macOS
      and Windows whenever the kernel or the example changes (`affected`). The project form (`hecate.project.lua`,
      `hecate test`, `hecate contract lint`) and the tutorial are carried to the Phase 3 `cli` and website items.
- [x] Benchmarks: plaintext and JSON scenarios. Delivered: `benchmarks/scenarios/plaintext` and `kernel-json` (named so that `bench json` keeps selecting the codec micro-benchmarks), the HTTP load generator `benchmarks/lib/http_load.lua`, both compared in `benchmarks.yml`; every finding below judged in [the report](reviews/phase-2-benchmarks.md): LO4 fixed, the others kept (P6 provisionally, until the `validation` scenario). **Carries three performance findings deferred from the Phase 1
      gate review** ([review](reviews/phase-1-review-package.md), "Minor"): judge each with a measurement, then
      keep or fix it, and note the result in the review: (RE2) three table allocations per suspend/resume on the
      scheduler hot path (`reactor.lua`, `context.suspend`; scenario `reactor/scheduler`, then `plaintext`);
      (J4) per-key allocation in the Rust encoder (`packages/json/native/src/lib.rs`; `bench json`); (LO4)
      `Logger:with_context` rebuilds the severity list (`logger.lua`; `bench log/logger`). **Also the `router` findings** of
      the 2026-11-02 review (performance-engineer, minor): at least four table allocations per match (segments, values,
      parameters, result), a second tree walk with a set and a list on 404/405 (cache the `Allow` lists per method set),
      the 9-argument recursive `tree.walk`, `rest_of` rescanning segments, the `%%(.?.?)` decode pattern; judge each with
      `packages/router/benchmarks/match.lua` (add a wide fan-out under the matched prefix; static matching drops about
      30 % at 30 000 routes, probably cache effects) and the `plaintext` scenario.
      **Also two `schema` findings** of the 2026-11-08 review ([review](reviews/schema-review-package.md), Performance,
      deferred after fix pass D): (P5) a class-bound build costs about 75 % more than a plain object build (three tables
      and one weak-table insertion; fill the instance directly); (P6) `format` validators cost 0.6 to 1.1 microseconds per
      call. Judge each with `packages/schema/benchmarks/validate.lua` (`build class-bound`, `validate string-email`) and
      the `validation` scenario, on a realistic mix, before touching them.

- [x] `reactor` follow-up: specify then implement `offload` (Lua functions on the libuv
      thread pool), split from the Phase 1 item (OQ-27). Delivered: the "Offload" section of
      `concurrency.md`, `reactor.offload(fn, ...)` and `reactor.OffloadError` over luv `new_work` (values copied by
      an own encoding, a fresh environment per call, `Reactor:run` waiting for in-flight work because luv crashes
      when the state closes with work in flight), tests including a child-process exit test, the guide
      `how-to/offload-cpu-bound-work.md` and the micro-benchmark `reactor/offload`; the queue with `max_offloads`
      and the other choices were decided by the owner in OQ-119.
- [x] `reactor`: the multi-process primitives of [ADR 0023](adr/0023-multi-process-serving.md)
      (`spawn`, `ipc` with handle passing, TCP `reuseport`, OQ-8, OQ-43); needed by `kernel`
      for multi-process workers. Spike OQ-8 delivered. `reuseport` needs luv with TCP
      `reuseport` (OQ-43): `reactor.supports_reuseport()` reports it and `auto` stays `round_robin`
      until then.

- [x] Spike OQ-11 (documentation tooling: site generator and code-reference renderer),
      report with rendered samples submitted to the owner before the website skeleton
      (resolved 2026-10-13: [report](spikes/OQ-11-doc-tooling.md), [ADR 0012](adr/0012-website-generator.md)).

- [x] Documentation: a how-to page "Before going to production" (`website/user/en/how-to/`), a checklist of what to verify before an
      application is deployed: log severity, no secrets in error messages (the logger redacts field names, not free text), what the
      default logger and the access log record (query strings), `logging.redact`, secrets declared in `secrets`, limits, development
      mode off. Written after the `kernel` item so that it names its real configuration keys. Delivered: [`website/user/en/guide/make-it-serious/before-going-to-production.md`](../website/user/en/guide/make-it-serious/before-going-to-production.md), reviewed against the code by `security-reviewer` and `dx-reviewer`; English only for now (`website/user/fr/how-to` does not yet mirror every page).

- [x] Examples: comment width and output placement (owner request, 2026-11-12). A task `check-examples` (run by the
      `docs-checks` and static-check jobs of `ci.yml`) fails on a line longer than 80 characters that holds a comment
      in `packages/*/examples/**`, `examples/**` and the Lua blocks of `website/user/en/**`, unless the line above carries
      the exception marker; the examples tests check that each printed or logged line is expected by a `-- Prints:`
      block directly under the line that produced it (one shared helper instead of a copy per package). Migrate every
      existing example and the website pages that include them; document both rules in `documentation.md` and
      `website/CLAUDE.md`. Both rules are part of the phase gates ("It works"). Delivered: `check-examples` (`tools/lib/examples.lua`,
      exemption marker `check-examples: allow-long-comment`, every website locale) and the shared runner
      `tools/harness/examples.lua` used by the examples tests of the ten packages; every example and the website pages
      that include them migrated; the rules in `documentation.md`, "Code examples"; reviewed by `test-engineer`.

- [x] Documentation and generators planned for Phase 2 that no item carried (OQ-121, owner decision of 2026-11-13;
      [gate report](reviews/phase-2.md), findings C10 and C11). The generators `gen-error-codes` (the error code
      reference page from the error classes and their codes, ADR 0018) and `gen-config-reference` (the configuration
      keys reference from the `config` declarations), each a `tools/` task with a `--check` mode run by CI and tested on
      fixtures, and the pages of `website/OUTLINE.md` still marked Phase 2: the how-tos "Problem details: mapping domain
      errors to RFC 9457 responses", "Filters" (what exists: authentication by a filter, CORS and compression written as
      filters; request identifiers are deferred, ADR 0025), "Concurrency: fork/join, select, deadlines, channels,
      protecting shared state" and "Multi-process deployment, graceful shutdown, health checks"; the references
      "Configuration keys" and "Error codes" (generated) and "Schema keywords and formats"; the explanations
      "Architecture and layers", "The object model" and "Concurrency model". English only (the French copies follow
      with the translation sync); code samples from tested example files. The outline line "Background work and
      offloading CPU-bound computations" duplicates the offload how-to and is removed; `gen-meta` moves to Phase 3
      (carried by the `cli` item). Delivered: `gen-error-codes` and `gen-config-reference` (pages built by `website.yml`,
      `--check` in CI); how-tos `map-domain-errors-to-problem-details`, `filters`, `concurrency`,
      `multi-process-deployment`; reference `schema-keywords-and-formats`; explanations `architecture-and-layers`,
      `object-model`, `concurrency-model`; tested examples in `hecate`, `reactor` and `core`.

- [x] **Phase 2 gate**: verification of the phase, as described in [Phase gates](#phase-gates). Open
      questions to put to the owner before Phase 3: OQ-46, OQ-13, OQ-17, OQ-38 and OQ-64
      (OQ-33, OQ-35, OQ-36 and OQ-40 were resolved at the Phase 1 gate).
      **Also triage (from the `examples/hello` review, dx-reviewer):** without the native module of `http`,
      `Application:serve` fails with `attempt to call a nil value (field 'Server')` (`kernel/application.lua`); it
      should raise an error that names `lua tools/run.lua build-native http`, as `hecate.net.tls` does for its module.
      Delivered: [report](reviews/phase-2.md), [coherence findings](reviews/phase-2-coherence-findings.md) and
      [reviewer wave](reviews/phase-2-review-package.md); every finding fixed (test first) or deferred to a named item, every
      open question decided by the owner on 2026-11-13 (OQ-13 and OQ-17 stay open as Phase 3 spikes); CI green on Linux,
      macOS and Windows.

Exit: `examples/hello` runs on three platforms with N workers; invalid input yields
RFC 9457 problem details; graceful shutdown drains in-flight requests.

## Phase 3 — Contracts and tooling → `0.1.0`

- [x] **First item of Phase 3 (owner decision of 2026-11-13): a readable writing style.** Write a "Writing style"
      section in `docs/architecture/documentation.md`, after the manner of *Programming in Lua* (Ierusalimschy): one
      idea per paragraph, a short example right after each new concept, a brief reminder of what a term means the first
      time a page uses it (linked to the glossary), short sentences and a lower density, the precise term and the exact
      claim always kept. Pilot it on the 8 pages written at the Phase 2 gate (the how-tos on problem details, filters,
      concurrency and multi-process deployment; the schema keywords reference; the explanations on the architecture, the
      object model and the concurrency model) and submit them to the owner before any other Phase 3 item starts. Once
      approved, the website item applies it to the rest of the site.
- [x] `kernel`: log the answers of the input step (owner remark on pull request #195, 2026-11-13). The `422` of
      inputs that do not conform, and the `400` and `415` of the same step, are built by `input.compile` before the
      action and never reach the guard, so nothing logs them. Meanwhile, a client-caused error that the guard maps
      below 500 (content over the limit, for example) is logged at `warning`. Make the two consistent: log these answers through the same logger,
      with the method, the path without the query and the violation codes, never the values (OQ-111, safe content).
      Choose the severity in line with the guard, test it first, and update
      `website/user/en/guide/make-it-serious/map-domain-errors-to-problem-details.md` ("The 422 of the inputs", "Where the guard logs").
- [x] `openapi`: OpenAPI 3.1 assembly, served endpoint, export, contract diff. **Also (owner answers on OQ-129,
      2026-11-14):** routes are always named explicitly by the user (`kernel` refuses a route without `name`; no
      default name), `operationId` is that name; an optional request body (`content_optional`); a shared HTTP status
      table in `core`, used by `http` and `openapi` (confirmed); the interface `Problem` in `core`, which the problem
      classes of `kernel` declare and `openapi` tests (confirmed); the ordered `tags` list
      with descriptions and `externalDocs` in the project settings. **Later, optional:** a controller-level default
      `tags` field, so that the routes of a controller need not repeat them.
- [x] `test`: test framework, runner, in-process client, fixtures, contract conformance,
      reporters (TAP, JUnit XML), coverage. **Also (T2, from the `http` test review):** a hand-built `Request` whose
      `content` is a table must be JSON-encoded or raise, not read as empty (`Request:read_content` today reads only a
      string); the in-process client uses the dispatch seam of OQ-78. **Also (from the `schema` review, OQ-96):** property-based generators derived from `hecate.schema` types (`generate`, `generate_invalid`, shrinking), which `schema` does not implement. **Moved out (owner decision of 2026-11-16):** the database fixtures of the
      fixtures item belong to the `sql` item (they need transactions); the `test` item delivers the container overrides.
      **Delivered:** the runner with events and the console, TAP, JUnit XML and JSON-lines reporters; discovery and
      command-line targeting; tags, parametrised tests and the virtual clock; the in-process client and `test.boot` with
      container overrides, response validation and route coverage; generators (`generate`, `generate_invalid`, patterns
      included) and properties with shrinking; line coverage with an LCOV report; parallel runs with live output; the
      how-to page (English and French) with tested examples; the manual Windows check; the package review
      ([test-review-package.md](reviews/test-review-package.md)). The repository's own tests move to it in the item
      below, the bootstrap harness is deleted there.
- [x] Spike OQ-13 (standalone CLI executable: Lua 5.5, the CLI modules and the native modules in one binary per
      platform; code signing on macOS and Windows), time-boxed, report and recommendation to the owner before the
      `cli` v1 item (owner decision of 2026-11-13). Report: [OQ-13](spikes/OQ-13-standalone-executable.md) (Linux
      prototype of a CLI-only binary; recommendation adopted by the owner on 2026-11-14, OQ-13 resolved).
- [x] Spike OQ-17 (split tool for the read-only mirrors: `splitsh-lite`, `git subtree split`, `git filter-repo`;
      determinism and speed), report to the owner before the mirrors item (owner decision of 2026-11-13).
- [x] `reactor.random(n)`, cryptographically secure bytes over libuv `uv_random`, used by the multipart boundaries of
      `http` (no `math.random` fallback), before `0.1.0` (OQ-73, owner decision of 2026-11-13).
- [x] `doc`: project documentation generator for user projects (configuration reference, code reference, guides,
      `hecate doc build`; the API reference was removed by the owner on 2026-11-17: the OpenAPI contract is the external
      documentation and a viewer is the user's wiring, OQ-141); the minimal generator and the code reference moved to Phase 1. **Carries deferrals
      from the Phase 1 gate review** (cross-platform review): refuse, with a `BuildError`, page ids that are not valid
      file names on Windows (`? : * " < > |`, trailing dots or spaces, reserved names such as `CON`) and normalise
      NFC/NFD names before the collision check, because a site is built from a tree authored elsewhere. **Also (from the `schema` review, OQ-96):** the `---@meta` file generation for LuaLS from the schemas of a project (carried here or by `cli`, to settle when `cli` is specified), which `schema` does not implement.
      **Also (OQ-38, owner decision of 2026-11-13):** the theme extension points for user projects: a site
      configuration `logo_path`, a CSS custom-properties override file for the colours, template overrides later if users ask;
      the hecate marks are never recoloured.
- [x] `unicode` and `unicode-data` (owner decision of 2026-11-17 on OQ-140, [ADR 0032](adr/0032-unicode-normalisation-packages.md),
      Accepted): the code package `hecate.unicode` (NFC, NFD, Hangul, canonical reordering, layer 0) and the generated
      data rock `hecate-unicode-data` versioned by the Unicode version (Unicode 18.0.0, `18.0.0-1`); the task `gen-unicode`;
      a `url` plus `sha256` entry kind for `fetch-fixtures`; conformance against `NormalizationTest.txt` (100% of the NFC
      and NFD columns); the nightly job `unicode-version`; the Latin table of `hecate.doc.internal.page_id` replaced
      (OQ-140 closed); `check-versions`, `gen-rockspecs` and `check-rockspecs` take the Unicode-version rule of the data
      rock. Needs `www.unicode.org` in the cloud allowed domains (`tools/cloud/README.md`, done). **Carried to the
      mirrors item:** the `split` and release tasks do not exist yet; when written, the mirror tag of `unicode-data` is
      the Unicode version (`v18.0.0`) and not `VERSION` (ADR 0032, "Publishing").
- [x] `doc` follow-up, audience (owner remarks on pull request #218, 2026-11-17; the part still open is OQ-144, the rest
      is resolved there). Delivered: the two audiences as two different websites (owner decision of 2026-11-21: one
      content tree per audience, `<guides_dir>/<audience>/<locale>/`, each built by the plain builder into
      `<output_dir>/<audience>/`; option `audiences`, default `{ "maintainer" }`; no front matter key, no `merged` mode),
      `llms.txt` and `llms-full.txt` of a project, the theme extension points. The `draft` page flag (`draft: true`, owner go-ahead of 2026-12-08). The move of the Hecate website into two trees is done (the `website` item below); there is no `check-audience` gate (the directory is the label) and no switcher feature (`top_links` carries an absolute link). `hecate doc build|serve` and the `doc` section of `hecate.project.lua` belong to the `cli` item below.
- [x] `cli` v1: self-contained executable, `new`, `install`, `add`, `remove`, `update`,
      `serve [--watch]`, `test`, `doc`, `contract`, `toolchain`, `doctor`, `version`.
      **Also (from the `test` item, owner go-ahead of 2026-11-16):** `hecate test` takes the options of
      `test.parse_arguments` (`--filter`, `--case`, `--tag`, `--exclude-tag`, paths) and a `--jobs` flag that sets the
      workers of `test.run_parallel`; a project that runs tests in parallel needs the rule for fixed ports and shared
      databases (see the `sql` item). **To do or check (package review of the `test` item, owner, 2026-11-16):** the
      console reporter should print, after the failures, the command that reruns them (the `--filter` of the failed
      tests); the default of `--jobs` (the package default is 2: `min(cores, 4)` is the candidate); and how long file
      names are shown in the suite lines (they are cut from the left at the width, so two files with the same tail look
      alike).
      **Also (from the `openapi` item):** `hecate contract export` (JSON, over `Application:contract`; YAML later, OQ-137),
      `hecate contract lint` (over `openapi.lint`, nonzero exit on an error finding) and `hecate contract diff <ref>`
      (over `openapi.diff`, nonzero exit on a breaking change).
      **Also (from the `doc` item, owner direction of 2026-11-18, OQ-143):** like `package.json`, `hecate.project.lua`
      holds a `doc` section with the options of `hecate.doc.generate_project_documentation` (`guides_dir`,
      `output_dir`, `sources_dir`, `package_name`, `site_configuration_path`, ...), filled with the defaults of the
      conventional layout when `hecate new` generates the project (`package_name` from the `name` of the manifest) and
      read by `hecate doc build`; the command's flags override the section. The manifest schema (ADR 0009,
      `cli-and-packaging.md`) gets the `doc` section then. Not implemented: the library takes the options as a table.
      **Also (OQ-13, resolved 2026-11-14):** the executable embeds Lua 5.5 and LuaRocks and is the interpreter of Lua
      5.5 projects (OQ-131, ADR 0029 Accepted and verified on the CI platforms; on Windows `lua55.dll` ships beside `hecate.exe` and `lfs` is embedded for LuaRocks); framework
      packages stay project dependencies; OQ-132 and OQ-133 are resolved (owner, 2026-11-22): the project runs in a child process supervised through `reactor`
      (signals, exit code, `--watch`); the platform manages running instances, `hecate serve` never daemonises, and the CLI
      generates a systemd unit (no Docker artefacts); toolchain
      archives per platform and architecture only for other Lua versions; installers (Windows setup executable, macOS
      `.pkg`, Linux archives, Homebrew, winget); `hecate.cli.digest` over the `digest` rock (ADR 0028), compiled
      into the host and checked on the platforms; a command to switch interpreters once Lua 5.4 is supported.
      **Also (OQ-122, owner decision of 2026-11-13, ADR 0023 amended):** `server.workers` accepts `"auto"` and
      defaults to it: `max(1, cores - 1)`, `cores` from `uv.available_parallelism()` (exposed by `reactor`), read on
      Linux within the cgroup CPU quota of a container when one is set (or documented as a limit); `hecate serve`
      without `--workers` reads `server.workers`; the generated `config/development.lua` and `config/test.lua` set
      `server.workers = 1`. Then update the pages that state today's default of 1: `website/user/en/how-to/
      {multi-process-deployment, before-going-to-production}.md` and `website/user/en/guide/ship-it/multi-process-serving.md`.
      **Also (OQ-121):** `gen-meta`, the LuaLS `---@meta` files generated from schemas, as a `tools/` task and through
      the CLI (file layout, naming and when it runs decided with the item).
      **Also (from the `doc` item, owner decisions of 2026-11-18):** `hecate doc build` (one site per audience, OQ-144; by
      default the maintainer one); there is no `hecate doc serve` (owner decision of 2026-11-24: the output is static
      files, like Javadoc, OQ-148). **To do (OQ-148, resolved 2026-11-24):** the built site must open from the file
      system: relative links between pages and to assets (no root-relative URL), the search index as a script file, a
      test that resolves every link and asset of a built page from the written files. When the project asks for a code reference (`package_name`), the command warns that LuaLS runs the plugin
      declared by any LuaLS configuration reachable from the documented directory (`.luarc.json`, `.luarc.jsonc`,
      `.vscode/settings.json`, including a `.luarc.json` inside the sources directory even when `language_server_config_path`
      points elsewhere), with full file and command access as the current user, and lets the user bail out
      (`[y/N]`, default no when nothing answers); a flag or environment variable makes it quiet and non-interactive for
      CI workflows (`--yes`, to settle with the CLI conventions). `hecate doc build` reads the configuration schema
      from the application (`Application:configuration_schema()`), the only source of the configuration reference.
      **Delivered (owner direction of 2026-11-18, OQ-143, names to confirm before the API is frozen):** the Lua entry
      point is `hecate.doc.generate_project_documentation(options)` (it replaces `hecate.doc.project.build`, no
      alias) with named options and defaults of the conventional layout (`sources_dir = "src"`, `guides_dir = "docs"`,
      `output_dir = "docs/dist"`, relative to `project_dir`).
      **Also (owner request of 2026-11-22):** shell completion of commands and options: `hecate completion bash|zsh|fish|powershell` prints a small script that calls a hidden `hecate __complete <words...>` command, which answers from the command declarations of `hecate.cli.parser` (names, two-word commands, option names, and values for options that declare them), so the command tree stays the single source; `--help` lists the install line per shell. Tested by golden outputs of `__complete` and of the four scripts; the PowerShell and zsh scripts are checked on the CI platforms where the shell exists. Dynamic values (rock names, toolchain versions) later, only offline and cheap.
      **Also (from the `examples/hello` item):** turn `examples/hello` into a Hecate project (`hecate.project.lua`, run
      by `hecate serve`, tested by `hecate test`, `hecate contract lint` in CI), as `examples/README.md` requires of
      every example from Phase 3 on; today it is `lua main.lua` and the repository harness.
      **Delivered:** the executable (static natives, embedded LuaRocks, Lua headers for C rocks, Windows manifest), every
      command of the list above except `toolchain`, `generate meta|systemd|workflow`, `package`, `--env`, the `doc`
      section, the `workers` default of `"auto"`, the static documentation sites (OQ-148), `examples/hello` as a project,
      the `cli-e2e` tests on the three platforms, the website pages in English and French.
      **Delivered (owner, 2026-11-25: "this pull request goes until 2 is met"; proven by the release rehearsal of the pull request):** the packages that a
      user installs from a file with the tool of the system, with no repository to host, no account and no certificate to
      buy, attached by the release workflow to the same draft as the archives, for the platforms of the first release
      (Linux x86_64; arm64 later): `.deb` (`hecate_<version>_amd64.deb`, `dpkg -i` or `apt install ./...`), `.rpm`, the
      Arch package (`.pkg.tar.zst`, `pacman -U`) and the Alpine package (`.apk`, built from a static musl executable;
      unsigned, so `apk add --allow-untrusted`), each with its `.sha256`; the pre-release form `0.4.2rc1-1` becomes
      `0.4.2~rc1-1` in the Debian and RPM metadata (tilde sorts before the release). Linux executables are built in a
      container whose glibc is old enough for every supported distribution (glibc 2.28, AlmaLinux 8; OQ-149) and
      `package-cli` refuses an executable that needs a newer glibc; every package is installed and run (`hecate version`) in
      a container of its distribution inside the release workflow (also in the rehearsal that a pull request runs).
      Order of the owner: (1) the archives, (2) these packages (both done), (3) the rest (the item "Distribution channels" of Phase 5).
      **Moved out (owner decisions of 2026-11-24 and 2026-11-25), nothing to implement before them:** `hecate toolchain`
      (later: compiled toolchains shipped by the project, nothing before Lua 5.4 is supported); the `crud` template (until
      the ORM and the migrations exist); the publication of releases and the pin of the tag of the `setup` action in the
      mirror `hecate-framework/hecate-actions` (owner gate, OQ-149); the `release` kind of `generate workflow`; a check of
      the generated workflow files (`actionlint`) and the French pages that the pages of this item link to (the item
      "follow-ups of the `cli` v1 item" before the Phase 3 gate).
- [x] Docker images (runtime and build variants, debian and alpine, amd64 and arm64). An image is the `hecate` executable
      of the release (checksum verified; it embeds Lua, LuaRocks and libuv, ADR 0029) on a base image with the system CA
      certificates; `build` adds a C toolchain. No Hecate module is compiled and no rock is installed in a Dockerfile: the
      framework is a dependency of the application, installed by `hecate install` (owner, 2026-12-01). Written and checked
      statically (`check-docker`); ticked at the owner's request (2026-12-01), **the build and the tests wait for the first release** (the executable is
      downloaded from it; `docker.yml` runs when a release is published and by hand), and arm64 needs the Linux aarch64
      executable of the release automation item; owner gate. At release also: pin the base images and Trivy by digest, and
      extend `check-docker` to reject `curl | sh`, `ADD <url>` and secrets in ARGs. **Also (OQ-135, amended by the owner on
      2026-12-01):** document a compose configuration for development (build image) and for production (runtime image), and a stack that shows the contract rendered: the application in the published runtime
      image with the project mounted and started by `hecate serve` (`development`, or `openapi.enabled = true`), and a
      viewer image such as Swagger UI reading `/openapi.json` from another origin (the shipped CORS filter, OQ-136; no
      reverse proxy); every image pinned by tag or digest. A `hecate generate compose` kind is a later item (see below).
- [x] `kernel`, `config`: shipped CORS filter configured by keys (OQ-136, owner direction of 2026-11-15): a global
      filter driven by `cors.*` configuration keys, settable from the environment of a container; tests first
      (preflight, credentials, refused combinations); how-to `filters` and the configuration reference updated.
- [x] Website: Diátaxis structure, English source, French locale enabled, MDN-like
      theme, getting-started tutorial, reference generated from annotations, built by
      `hecate doc` (ADR 0012, after OQ-11). Pages may be drafted as Markdown earlier.
      The getting-started tutorial ("Your first API", documentation.md) walks through `examples/hello`, verbatim
      once `hecate new` exists.
      **Carries a deferral from the Phase 1 gate:** bring the French pages in step with the English ones (the
      `shield` section of `deadlines-and-cancellation`, the `BufferedWriter:close` and 16 KiB text, the sockets
      how-to, json `out_of_memory`) and refresh every stale `source_revision` stamp (OQ-64; findings A44 and B32 of
      `docs/reviews/phase-1-coherence-findings.md`; row M1 of `docs/reviews/phase-1-review-package.md`).
      **Also (found while moving the website into two trees, pull request #229):** the French reference index
      `website/user/fr/reference/index.md` lists 11 of the 17 packages of the code reference and none of the generated
      pages; bring it in step with `website/user/en/reference/index.md` (`openapi`, `test`, `hecate`, `unicode`,
      `unicode-data`, `doc`, the error codes and the configuration keys), and translate the French mirror of the two
      maintainer pages if the owner wants the maintainer site in French (today it falls back to English).
      **Also carries the French mirror of `http` (Phase 2 item, pull request 52):** translate the six English pages
      `website/user/en/guide/down-to-the-network/http-model.md` and `website/user/en/how-to/{serve-http, stream-http-content, use-the-http-client,
      http-limits-timeouts-and-tls, handle-forms-and-multipart}.md` (terminology in `website/user/fr/glossary-terms.md`: add *origin*,
      *head*, *persistent connection*, *pipelining*, *lease*, *grace period*, *action*), stamp their `source_revision`, and check
      that the generated `http` reference (added to `DEFAULT_PACKAGES`) builds in both locales with `--strict`.
      **Also (Phase 2 gate):** a how-to on building an application with the kernel (feature modules, controllers,
      `hecate.respond`, problems) and tested examples for `kernel` and `hecate` (`packages/*/examples/`)
      ([Phase 2 gate report](reviews/phase-2.md), row P7). Translate into the French glossary the rows added to the
      English one in Phase 2: *violation*, *class-bound schema*, *presence set*, *work budget*, *validator*, *build*,
      *Representable*, *represent*, *fail-fast mode*, *minor units*, *union (sum type)*, *path template*, *route table*,
      *dot segment* and *service scope* (finding C9 of `docs/reviews/phase-2-coherence-findings.md`).
      **Also (owner decisions of 2026-11-13):** apply the writing style of the first Phase 3 item to every page (done
      for every English page in pull request #195; the French pages follow with their translation);
      Mermaid diagrams (OQ-128): the ADR for the dependency ([ADR 0033](adr/0033-vendored-browser-libraries.md),
      Accepted: a vendored copy of `mermaid.js`, loaded only on the pages that hold a diagram, no CDN) and the
      support in `hecate.doc` (a ` ```mermaid ` block becomes a diagram) are written; diagrams in the explanation
      pages remain.
      **Also (found while restyling, pull request #195):** the `serve-http` how-to writes through `io.stderr:write` in an
      inline `on_error` snippet, which the output rule refuses in example files.
- [x] Meta-rock `hecate` (standard edition): the rockspec depends on the twelve packages of ADR 0005 and the meta-module re-exports the kernel surface.
- [x] Read-only mirrors (ADR 0017): `split`, `mirrors ensure`, `check-mirrors`, the tag of the `unicode-data` mirror is the Unicode version and not `VERSION` (ADR 0032),
      `split.yml`; Homebrew tap repository (applies OQ-17: `splitsh-lite` pinned, `git subtree split` as fallback, see the [spike](spikes/OQ-17-split-tool.md)).
- [x] Publish all rocks to luarocks.org (sources from mirrors). The mechanism is built (`publish.yml`, `release publish-rocks`, see the release automation item). Done by the release `0.1.0rc4-0` (2026-12-09, after three attempts, `0.1.0rc1` to `rc3`, that each found a defect of the release machinery: see the changelog): the 31 rocks are on luarocks.org, the binary rocks of `net` and `json` too, and `luarocks install hecate 0.1.0rc4-0` works (OQ-157, resolved).
- [x] Download page of the website (owner request of 2026-12-05; for Hecate's own site only, not a feature of `hecate.doc`
      for user projects): a proper page in its own section of `website/` where a visitor downloads the `hecate` CLI.
      It lists the published versions (data from the GitHub releases API, fetched at build time or by the page), detects
      the visitor's platform (operating system and architecture) and offers the matching archive or package first, while
      letting them pick another one, shows the checksums and, briefly, how to install, and sends the visitor to the
      "install hecate" guide once the files are downloaded. First step: a preview built from **fake release data**
      (a fixture of releases, several versions with a pre-release, every platform), submitted to the owner to judge the
      look before any real release exists; then the real data source. Depends on the release automation item (asset
      names, grouped release notes) and on the install guide; French version with the website translation tooling.
      **Delivered (pull request #265):** the task `gen-download-page` (`tools/lib/download_page.lua`, `website/download/`) writes `download/<locale>/index.html` (English and French) next to the user site, with the theme of `hecate.doc`; Linux, macOS and Windows tabs, a Linux distribution choice (other = archive), the recommendation by a small script (the page is complete without it), the checksums from the `digest` of the release assets; `--from-github` in `website.yml`, `--fixture` for the preview; "Download" entry in `top_links`. A page built by this task is not a Markdown page of `hecate.doc` (safe mode drops scripts), so it is not part of the search index or the navigation tree.
- [x] Third-party dependencies page of the documentation website (owner request of 2026-12-05; the item does not belong to
      release automation): a generated page of the Hecate website that lists every dependency used by the framework, with its
      version and its licence: the Lua rocks that the packages depend on, the Rust crates compiled into the native modules
      (`packages/*/native/LICENSES-rust.md`, `gen-rust-licences`), the vendored C libraries, and the tooling and fonts of
      `THIRD_PARTY_NOTICES`. The data comes from files that already exist or are generated (the SBOM of `release sbom`, the
      licence pages, `deny.toml`), never typed by hand, and a check fails when the page is stale. English source and French
      translation; for Hecate's own site only, not a feature of `hecate.doc` for user projects.
- [x] `hecate generate workflow` (owner clarification of 2026-12-06): a curated set of GitHub workflows that users of Hecate can adopt on their projects, and the generation of those files into a project, as drafts for the very specific cases: `ci` (tests on a pull request), `contract`, `docs-pages` (documentation website) and `release` (packaging the application for deployment, a draft GitHub Release). `docs-pages` and `release` are drafts that the user completes. Not part of the item: regenerating the monorepo's `website.yml` (it serves Hecate's own site), and publishing rocks (a web application is not a rock; rock publication by authors of extension libraries is a separate, low-priority item, with `hecate publish`).
- [x] `hecate generate compose` (owner request of 2026-12-01), after the Docker images item. For now it stays very simple:
      it writes, into `docker-compose.yml` (or the file name the user asks for), the example that the documentation
      provides (`docker/compose/compose.dev.yaml`, `compose.prod.yaml`, the how-tos `run-with-docker-compose` and `render-the-contract-with-docker-compose`) with the Hecate
      version filled in, and nothing more: no compose file tailored to the project.
- [x] Release automation: `release.yml` (including one LuaRocks binary rock per platform for
      the native modules of `net` and `json`, ADR 0021), `docker.yml`, `cli-e2e.yml`, `website.yml`
      and the `release *` tasks. **Also (owner request of 2026-12-01):** the Linux executable for aarch64: the same build
      line as x86_64 on an arm AlmaLinux 8 image (glibc 2.28, a native arm runner), packaged as
      `hecate-<version>-linux-aarch64.tar.gz` with its `.sha256`, and the arm Alpine package (static musl), so that the
      arm64 Docker images can be built; `package-cli` already accepts `aarch64`, `linux_package` writes x86_64 only (done for the `.apk`: `--format=apk --arch=aarch64`, job `build-linux-musl-arm`; the arm64 `.deb`, `.rpm` and Arch packages stay x86_64).
      **Also (owner, 2026-12-01, OQ-154):** the Linux packages are signed (`.apk`, `.deb`, `.rpm`, Arch), and the images keep
      installing the packages (the Alpine image installs the `.apk`, with the project key once it exists).

      **Also (owner request of 2026-11-18):** every binary rock of a native Rust module ships the licence page of
      its module, `packages/<name>/native/LICENSES-rust.md` (generated and checked in CI by `gen-rust-licences`;
      the licence of each crate compiled into the binary requires its notice to accompany the binary), as the
      licence file of the rock, and `check-rockspecs` or the `release` tasks verify that it is there.

      **Also (OQ-46, owner decision of 2026-11-13):** fill `modules` of every rockspec (Lua sources and native
      modules) and extend `check-rockspecs` to compare `modules` with `src/`.

      **Done (2026-12-05, pull request #247 and the following):** the `release` tasks (`verify`, `prepare`, `sbom`, `rocks --plan`,
      `sign`, `sign-packages`, `publish-rocks`, `packages`, `notes`), `release.yml` (builds for Linux x86_64 and aarch64, macOS and
      Windows x86_64 and aarch64; the Linux packages (`.deb`, `.rpm`, Alpine `.apk` for both architectures, Arch for x86_64) signed
      by the `sign` job (OQ-154); binary rocks, SBOM, public keys, `SHA256SUMS`, grouped notes; draft release), `release-prepare.yml`
      and `release-tag.yml` (OQ-156), `publish.yml` (rocks on luarocks.org and the Homebrew tap, after the owner publishes the
      draft), the push of the Docker images to Docker Hub (`docker.yml`, jobs `push` and `manifest`), the Alpine images installing
      the signed `.apk` with `keys/hecate-apk.rsa.pub`, OQ-46 `modules`, the licence page of the binary rocks. `cli-e2e.yml` is
      covered by `ci.yml`, `website.yml` exists. **Left to the first release, which verifies it** (these steps need a real release
      and the owner's credentials): the first run of the `release` environment with the real keys, OQ-157 (the meta-rock and the
      binary rocks on luarocks.org), the Docker Hub namespace (`RELEASE_DOCKERHUB_USERNAME`), the first `release-prepare` run
      (dry run advised). winget stays postponed (owner, 2026-12-05); the Arch package for arm waits until someone asks. **Verified by the release `0.1.0rc4-0` (2026-12-09):** the `release` environment with the real keys, OQ-157, the Docker Hub namespace, the push of the formula to the tap and the first `release-prepare` run all worked, after fixes found by `rc1` to `rc3` (see the changelog).
- [x] `test`: the repository's own tests run under `hecate.test`, and the bootstrap harness is deleted (ADR 0008,
      verification: "Phase 3 exit: every package's tests run under `hecate test`; the bootstrap harness is deleted";
      owner confirmation of 2026-11-16). After the `test` item. To do: (1) give `hecate.test` what the harness has
      and the tasks rely on: the per-test timeout (`HECATE_TEST_TIMEOUT`), the leak check (`HECATE_TEST_LEAKS`), line
      coverage with the LCOV report and the thresholds (task `coverage`), the examples runner
      (`tools/harness/examples.lua`, which checks the `-- Prints:` blocks) and a command-line entry point that the
      `test`, `coverage` and `leaks` tasks call, with `test.run_parallel` in place of the worker pool of the tasks;
      **also (package review of the `test` item, finding N1):** a test runs inside a reactor and a reactor cannot start
      inside another, so a test that calls `Runner:run` (the tests of the runner, of the reactor and of the reporters)
      cannot run under `hecate.test` as it is: add a case field that runs the tests of that case outside a reactor
      (design it in this item) before those files are migrated (owner, 2026-11-16: these tests simply run
      synchronously, although they are unit tests);
      (2) migrate the test files (about 260, of which about 240 use `harness.test`): `require("hecate.test")`, and each
      file ends with `core.finalise(T)` (owner decision of 2026-11-16: keep the object-model paradigm, no shim),
      package by package in layer order, checking every package on the three platforms; (3) **owner decision of
      2026-11-16:** the rule of `tools/CLAUDE.md` that tools must not require Hecate packages is relaxed for the tests
      under `tools/tests`, so that no test lives outside the one framework (ADR 0015 does not state that rule; update
      `tools/CLAUDE.md`, `tools/README.md` and `docs/architecture/testing.md`, "Bootstrap harness"); (4) **owner decision of
      2026-11-16:** the complete solution for a framework that tests itself, as the established test frameworks do:
      a CI job runs the whole suite of the repository under a pinned earlier release of `hecate.test` (its version
      recorded in the repository, bumped deliberately) and the same suite under the current checkout; a disagreement
      between the two is a finding. Until a first release exists, the pinned build is a recorded commit. The job is
      written and documented in this item, and the migration stays reversible until every package passes; (5) delete `tools/harness/`.
      **Delivered (pull request #270):** `hecate.test` gained the runner options `timeout` and `leaks`, the case field
      `synchronous` (a case whose tests run a reactor or a runner themselves, N1), `hecate.test.main` (the command-line
      entry point: TAP, `HECATE_TEST_TIMEOUT`, `HECATE_TEST_LEAKS`, `HECATE_TEST_COVERAGE`, exit status) and
      `hecate.test.examples` (the runner of the `-- Prints:` blocks). Every test of the packages, of `tools/tests` and of
      the examples runs under it (first through a runner of `tools/`, now through `hecate test`; the process-level watchdog
      was not carried over, the per-test timeout replaces it); the rule of `tools/CLAUDE.md` is relaxed for the tests; `tools/harness/` is deleted.
      The task `test-pinned` runs the packages under a pinned earlier build of `hecate.test` (`tools/pinned-hecate-test`,
      a commit until a first release exists; a Linux step of the CI job, `testing.md` "Self-hosting"). Since the owner decision of 2026-12-07 (everything the test CI does must be possible for a user with Hecate alone) the CI runs
      them with `hecate test`, see the items below (OQ-164, resolved by that decision). **Found on the way:** the coverage of `router` and `schema` fell
      under the threshold until the recording started before `hecate.test` was loaded; a segmentation fault of the native
      JSON encoder, a use of freed memory in the `mlua` binding library, fixed in `hecate.json` (OQ-162, resolved;
      the same exposure of `net` and `doc`: OQ-163); `examples/bookshelf-traffic` called `reactor.run` inside a test.
- [x] `website`: move the Hecate website into `website/user/` and `website/maintainer/` (OQ-144, owner decisions of 2026-11-21), before `0.1.0`: every URL changes, and changing URLs after a release is breaking. Two trees, each built by the plain builder into its own directory (`/user/en/...`, `/maintainer/en/...`), `/` redirecting to the user site, the French mirror moving with its English page, one `site.lua` for both and an edit-link template naming the tree directory, the code reference split (public symbols to the user tree, internals to the maintainer tree: `reference_site.run` with `audience_locale_dirs`), the two entries of `top_links` pointing at the other site, and a check of the links between the two trees added to `check-links`. The classification is approved (owner, 2026-11-21): [docs/reviews/website-audience-classification.md](reviews/website-audience-classification.md). Also: the section "The life of a request" of `architecture-and-layers` becomes the user page `explanation/life-of-a-request.md` (French page with it); the maintainer site publishes `docs/architecture/` and the ADRs as generated pages (git-ignored, the files stay the source of truth; a task writes them into the maintainer tree with a title and a description and rewrites their links; the mechanism is settled when the item starts); `docs/roadmap.md`, `docs/open-questions.md` and `docs/reviews/` are published on the maintainer site too (owner decision, delivered by the same task). **Delivered (pull request #229):** the pages moved (all but `architecture-and-layers` and `measure-performance` to the user tree), "The life of a request" is the user page `explanation/life-of-a-request.md` (French page with it), two builds (`dist/user`, `dist/maintainer`, `/` redirecting to the user site), `bin/build.lua --internals-into` splits the code reference, `check-links` resolves links between the two trees, and the task `gen-maintainer-docs` publishes `docs/architecture/` and the ADRs as generated pages of the maintainer tree. The edit link of the two trees is the `audience` option of the builder (OQ-146, owner decision).
- [x] `core`, `doc`, `config`, `cli`: one shared sandbox for Lua files that only describe data (owner decision of 2026-11-22). Today
      `hecate.doc.internal.sandbox` (instruction and memory limit on a coroutine hook, added with the `doc` hardening of
      2026-11-19) has a copy in `hecate.cli.internal.sandbox` (manifest), and `hecate.config` loads its files with its own
      `load(text, "@" .. path, "t", {})` (check whether it has the limits). Move the guard to a public module of `core`
      (name to settle with the item, for example `hecate.core.sandbox`; `core` stays dependency-free and does no I/O),
      with its tests and the limits of the C calls it cannot bound documented; make `doc`, `cli` and `config` call it and
      delete the private copies; `configuration.md` and ADR 0009 point to it. Before `0.1.0`: a public module of `core`
      is frozen with the API.
      **Delivered:** `hecate.core.sandbox` (`run`, `INSTRUCTIONS`, `KILOBYTES`), the private copies deleted, `config` runs its files under it. ADR 0009 stays Accepted and names the module in its Decision (amended in place, with the owner's permission, 2026-12-03); `configuration.md` and the READMEs point to it too.
- [x] `cli`, `tools`: follow-ups of the `cli` v1 item, to finish before the Phase 3 gate (owner instruction, 2026-11-25):
      a `tools/` task that validates the workflow files (`actionlint`, or the equivalent offered by the CI platform) over
      the files that `hecate generate workflow` writes and over `packages/actions/setup/action.yml`, run in CI (OQ-149 (5)); the
      French pages that the pages of the `cli` item link to and that exist in English only (`configure-an-application`,
      `serve-and-export-the-contract`, `multi-process-deployment`, `before-going-to-production`, `theme-tokens`,
      `reference/configuration-keys`): translate them, then replace the plain text of the French `cli` pages by links.
      Delivered in pull request 251: the task `check-workflows` (actionlint, run in CI) and the French pages (the website rewrite of
      pull request 240 brought its own French guide, which replaced the five pages and the plain-text links). Remaining: the next
      paragraph.
      Also (owner, 2026-12-01, OQ-153): `hecate install` compiles the rocks that need it (for example `luv`, a source rock
      built with CMake): the executable carries the Lua headers and the libraries it needs and a C toolchain is the only
      prerequisite; verify it on the three platforms (ADR 0029 left it unchecked) and give a clear error naming the missing
      compiler.
- [x] `cli`, `reactor`: stop the whole tree on Windows (found by the cross-platform review of the `cli` item): `kill` is
      `TerminateProcess`, so stopping `hecate serve` or `hecate run` leaves the application process running, holding its port and
      the executable. Give `reactor.spawn` a Windows job object with kill-on-close (the `own_group` option has no effect on
      Windows today), make the supervisor of `serve.lua` use it, and delete the `taskkill /T` workaround of
      `tools/tests/cli_e2e_test.lua`. Test on the Windows runner.
      **Owner decision (2026-12-06, OQ-158 option b):** `Process:kill` runs `taskkill /T /F` on Windows (implemented, Windows job green). The job object stays a later option; the `taskkill` of `cli_e2e_test.lua` stays, since it ends a supervisor from outside.
- [x] `cli`, `test`: the tests of `serve.lua` (`serve_test.lua`) order events with real sleeps of 0.02 to 0.05 seconds, which
      can flake on a loaded runner; drive them with the virtual clock of `hecate.test` and with signals and events (a
      `wait_until`), as the testing documentation and ADR 0008 require.
- [x] `cli`, `tools`, before the first release: pin the macOS deployment target of `build-cli` (`MACOSX_DEPLOYMENT_TARGET`,
      architectures) so that a binary built on a recent runner runs on older macOS; resolve the path of the executable with
      `realpath` when it was found through `PATH` (bare `argv[0]`), and match the `.lua` extension of a script argument
      case-insensitively on Windows and macOS.
- [x] `cli`: hardening and test gaps left by the review of the `cli` item (security, cross-platform and test reviews of
      pull request 231): native rocks are checked by their rockspec and their Lua modules and scripts
      (`portable_files`; the compiled libraries stay uncovered, OQ-160); `hecate package` leaves secret-looking files of
      `config/` out; stricter parsing of untrusted lock and rockspec text; `--` before script paths and
      `git show --end-of-options`; systemd hardening options and a warning when no user is given (no default account is
      invented); property tests for `manifest_edit`, `constraint` and the lock round trip; negative cases of
      `constraint` and `manifest_edit`; a real `git show` and a real `hecate package` end to end test;
      `completion_shells_test` and `runner_test` with the running interpreter; end to end runs in a directory with a
      space and with non-ASCII characters; the CI strictness of `cli_bundle_test`. A symlink-aware check for
      `hecate run` through the new `fs.realpath` of `hecate.reactor` (OQ-159, resolved). The compiled libraries of
      native rocks stay uncovered (OQ-160, accepted by the owner). Watched, not fixed: the Linux libuv configure failure of
      `build-cli` (OQ-161).
- [x] `test`, `cli`: the per-test timeout and the leak check are reachable from `hecate test` (owner: must have,
      2026-12-07). `--timeout <seconds>` and `--leaks`, and the same settings in `hecate.project.lua`, forwarded to
      every worker of `--jobs` (today `run_parallel` rejects `timeout` and `leaks` as unknown options). The process-level
      watchdog of `tools/test_file.lua` (a loop that never suspends) is not carried over: as long as the per-test timeout
      can be set, the job-level limit of a CI is the backstop (owner: okayish). Reference and guide updated.
- [x] `test`, `cli`: tests that must run one at a time (owner: a major element, 2026-12-07). `hecate test --jobs N` runs
      the files that may run together in parallel and the others after them, one at a time, so that a user's CI does
      what ours does today (unit tests in a pool, integration tests and examples serially). Design: OQ-165 (conservative
      default meanwhile: two invocations by path, documented in the guide).
- [x] `test`, `cli`: report formats a CI or an IDE reads (owner, 2026-12-07: IntelliJ). `--reporter console|tap|junit|json`
      and `--output <file>` (the reporters exist as classes and cannot be chosen from the command line today); how an
      IDE runs one test (`--filter`, `--case`) documented; a check with the JUnit XML schema.
- [x] `test`: say which file and which test is running (owner: very frequent need, 2026-12-07). The console reporter in a
      CI (`CI=true`) names each file as it starts, and a failure or a hang names what was running; the JSON-lines
      events already carry `test_started`. Replaces the `# test <file>` lines that `tools/tasks/test.lua` writes.
- [x] `test`, `cli`: line coverage from `hecate test` (owner: needs an implementation, 2026-12-07). `--coverage`
      writes an LCOV report, merged across the workers of `--jobs`; thresholds, overall and by path pattern, that fail the
      command (`--min-coverage` and the project file); replaces the task `coverage` and `tools/lib/coverage.lua`
      (`LineCoverage` already records, merges and writes LCOV through the library API; the gate and the command line
      are missing).
- [x] `cli`, `test`: tests of a repository with several packages (owner: an interesting feature, 2026-12-07). The module
      path of `hecate test` takes the `src` of the other packages of a workspace, as `tools/` does for `packages/*/src`.
      **Needed by the next item for this repository** (30 packages in one tree): move it after the gate only if that
      item moves with it.
- [x] `ci`, `tools`, `test`: the CI of this repository runs its tests with `hecate test`, and nothing of `tools/` takes
      part in running them (owner decision, 2026-12-07). Then `tools/test_file.lua`, `tools/lib/pool.lua` and the tasks
      `test`, `coverage` and `leaks` are deleted (or reduced to one call of `hecate test`), the entry point of `hecate test`
      is `hecate.test.main` (the duplicate logic of `packages/cli/src/hecate/cli/commands/tests.lua` goes), and
      `test-pinned` runs `hecate test` with the pinned build. Needs the items above. Ticks the item "the repository's
      own tests run under `hecate.test`". **Delivered (pull request #270):** the Test step of `ci.yml` and the nightly leak and
      coverage jobs run `lua packages/cli/bin/hecate.lua test` (the command of a project, started from the sources of the
      checkout) with `hecate.project.lua` at the root (module path of every package, native module path, stages, timeout);
      the examples run with `--module-path <example>/src`. `tools/test_file.lua`, `tools/lib/pool.lua`, `tools/lib/coverage.lua`,
      `tools/lib/leaks.lua` and the tasks `coverage` and `leaks` are deleted; the task `test` stays as a thin alias that maps
      package names to the arguments of `hecate test` (the many commands of the documentation and of the agents keep working);
      `test-pinned` runs each file through the entry point of the pinned build (`hecate.test.main.run`), because that build
      predates `hecate test`. The tests that failed under the command without a leading path (`docs_pages_test`, `setup_luals_test`)
      no longer assume an absolute path, two reactor tests no longer assume that the test process has no parent peer (a worker
      has one), and `arg[-1]` is set in workers.
- [x] `core`, `net`, `doc`: the helper for native modules (OQ-163, resolved by the owner on 2026-12-08: option 1). One
      function in `hecate.core` (for example `core.require_native`) loads a native module built on `mlua` on a thread that
      is kept for the life of the process, so that an error of its own cannot read a thread that a collection freed
      (the cause is OQ-162, fixed for `hecate.json` in `internal/backend.lua`). Apply it to `hecate.net.tls_native` and
      `hecate.doc.native`, and to the tests that load them; `json` may use it too. The report to the `mlua` project and an
      update of it are later (owner).
- [x] `tools`, `test`: the macOS sanitizer run works again under `hecate test` (found by the Phase 3 gate, pull request #300, job
      `sanitize (macos-latest, clang)` of `native.yml`: every worker of `hecate test` ends with "Interceptors are not working,
      AddressSanitizer is loaded too late", so the `DYLD_INSERT_LIBRARIES` of `sanitize` does not reach the workers that
      `hecate.test` spawns). Not caused by the gate: the job runs only when native code changes, and the item "the CI runs
      its tests with `hecate test`" (#270) moved the tests into workers. Check on macOS CI: how the environment reaches a
      worker (the parent loads the sanitized modules, the workers do not), then fix in `tools/tasks/sanitize.lua` or in
      `reactor.spawn`, and keep a test. Done: ASan strips `DYLD_INSERT_LIBRARIES` from its own environment by default, so `sanitize` sets
      `strip_env=0` (`tools/lib/sanitize.lua`, unit test); the macOS `sanitize` job is green.
- [x] `docker`, `ci`: base images pinned by digest (owner go-ahead, 2026-12-10, after the OpenSSF Scorecard findings
      `Pinned-Dependencies` seen by the Phase 3 gate). The Dockerfiles of `docker/` start from one `base` stage pinned by the
      digest of its manifest list; the images of `release.yml` are pinned the same way; Dependabot's docker ecosystem updates the
      Dockerfiles; `docker/README.md` ("Base image pins") says how to refresh the others. `fedora:latest` and
      `archlinux:base` stay unpinned (rolling by design); the `<version>` placeholders of `examples/bookshelf-shipped` cannot
      be pinned. Not built locally (no Docker daemon in the cloud session): the first `docker.yml` run after this item is the check.
- [x] `tools`, `ci`: ClusterFuzzLite for the Rust fuzz targets of `net` (owner choice, 2026-12-10, [ADR 0034](adr/0034-clusterfuzzlite-for-continuous-fuzzing.md), Accepted; answers the Scorecard `Fuzzing` finding): `.clusterfuzzlite/`,
      the workflows `cflite_pr.yml` (pull requests), `cflite_batch.yml` (nightly, 3600 s) and `cflite_cron.yml` (pruning). Verified by CI on pull request 300: the
      `cflite (pr, address)` job builds the image and fuzzes the four targets (three fixes of the build were needed: the
      build context, the order of the Lua library at the link, and the cdylib).
- [x] `tools`, `ci`: the C fuzz targets of `json` (`decode`, `decode_limits`) and `http` (`parse`) on ClusterFuzzLite (ADR 0034, first slice
      covers the Rust targets of `net` only): `.clusterfuzzlite/build.sh` must build them with the C toolchain of
      `tools/tasks/fuzz.lua` (Lua headers and library, seeds). The owner chose no storage repository (2026-12-10: the corpus travels as a workflow artifact). Before the Phase 3 gate is ticked, or deferred by the owner. Done (2026-12-13): `.clusterfuzzlite/build.sh` builds `json:decode`, `json:decode_limits` and `http:parse` with the `CC`, `CFLAGS` and libFuzzer engine of ClusterFuzzLite and the seeds of `http`; `cflite (pr, address)` built and ran them on the pull request.
- [x] `docs`: terminology pass of the website (Phase 3 gate, terminology review, rows T7-T17 of [phase-3.md](reviews/phase-3.md)): "settings" and
      "options" instead of "configuration" in the English guide (122 occurrences in 33 files) and "réglage" in the French pages, `RunSettings`
      and `ErrorExpectation` in `test`, and the glossary decisions the review asks for (is "settings" allowed for a test run; entries for
      manifest, template and project script). English and French together, `check-translations` stamps. Done (2026-12-13): "settings"/"réglage" replaced in the guide (38 pages, prose only); the owner asked for the decisions to follow the naming rules: glossary rule 4 (configuration, option, key; never "setting"; a product's own name is kept, `.vscode/settings.json`), entries for manifest, project template and project script (English and French), `hecate.test.settings` is `run_options` and `RunSettings`, `CoverageSettings`, `ErrorExpectation` are `RunOptions`, `CoverageOptions`, `ExpectedError`.
- [x] `cli`, `test`, `doc`, `openapi`: API consistency of the Phase 3 commands (Phase 3 gate, API review, rows A4-A21): one meaning for `--output`
      (file or directory), `reporter` against `reporters`, the default of `jobs` in `run_parallel` against `hecate test`, which of `parse_arguments`
      and `settings.parse` scripts use, `--audience` validated in the CLI, `sites` in the `--json` result of `doc build`, error levels and
      constructor shapes, `@async` on `fun` fields, the `SelectOptions` name, help placeholders and defaults, `--min-coverage` without
      `--coverage`, `--workers` validated. Reproduce A20 and A21 first (suspected). The API is not frozen: a rename is allowed now.
      Progress (2026-12-13): done: `--audience` validated, `sites` in the `doc build` JSON result, `SelectOptions` renamed `BuildReporterOptions`, `--help` names option values and aligns summaries, `--workers` was already validated in `serve` and `generate systemd`, `--min-coverage` without `--coverage` was reproduced and is not a defect (it records coverage in memory and enforces the minimum; exit 1 below it). Checked and kept, by the rule that a name follows its type: `reporters` (a list of names in the run options) against `reporter` (one `Reporter` object in `run_parallel`) and the singular repeatable flag `--reporter`; `run_parallel` defaults to 2 jobs because it is the parallel runner, `hecate test` runs in one process unless `--jobs` is given (both documented); `test.parse_arguments` is the selection subset that `run_options.parse` builds on (scripts call `main.run`). Decided: `--output` is a file for the commands that write one file and a directory for `doc build` (the help and the CLI reference say which, 2026-12-14). Error levels checked: of 443 `error(core.ArgumentError(...))` in `packages/*/src`, 355 give level 2 or 3 (the caller), 18 give 0, one internal call gives none (`schema/internal/emission.lua:105`); no change. Constructor shapes: `core.XError("message")` and `core.XError({ message =, context = })` are both accepted by `hecate.core` by design. **`@async` on `fun` fields (audit of 2026-12-14, report-only agent, spot-checked):** about 100 of about 243 annotations in `cli`, `doc`, `test`, `http` and `kernel` store a function that suspends and are not written `async fun` (none is `async` without suspending): the filesystem and process dependencies of the CLI commands (`fs.read/write/exists/list`, `run_process`, the `main` of `run`), `hecate.doc.FileSystem` (every method of `SystemFileSystem` suspends), `Site:emit`'s `write`, the `action` of `http.Server`, `serve_request` and `test.Client`, `ContentStream` `pull`, the kernel chain (`Filter.handle`, `next`, `Action`, `serve`, `compile`), the lifecycle methods of `test.Case`, and `ServeChild.wait`, `signals.wait`, `changes()` in `cli/serve.lua`; five could not be decided (`last_updated`, `examples`, `on_response`, `on_error`). **Applied (2026-12-14):** `async fun` is written on the function fields that the framework calls from a reactor coroutine and that may suspend, in `cli`, `test`, `http` and `kernel` (`doc` earlier). Decided: `on_response`, `on_error` and `on_accepted` are `async` (they run in a connection or reload coroutine); the step returned by `input.compile` is `async` (compile itself stays sync); `last_updated` and `examples` are not function fields of these packages; `fs.read` of the generate, `doc` and `test` commands stays `fun` (the real one runs its own reactor before the command's `run`); `start` and `kill` of the served child stay `fun` (they do not suspend); the shipped `Reporter.handle`, loggers, `saturated`, `serialisers` and the `services` binders stay `fun`. **`await-in-sync` is not enabled** in `.luarc.json`: with it, LuaLS reports about 90 call sites (closures passed to an `async fun` parameter are not inferred as async, and local functions need a `---@async` tag); enabling it is a separate item that tags those functions.
- [x] `tools`, `ci`: supply chain of the release (Phase 3 gate, security review, rows S2, S3, S10, S11, S13, S16): `rustup-init` pinned and checked,
      the binary rocks attested in `release.yml` and verified in `publish.yml` before `luarocks upload`, the API key out of the argument list,
      the signing secrets in the step that needs them, the checksum of the release archive in the Docker build not read from the archive's own origin,
      `curl --proto '=https'` in `bootstrap.sh`.
- [x] `cli`: install and package hardening (Phase 3 gate, security review, rows S4, S5, S7, S8, S9, S12, S17): `rocks_servers` must be `https://`
      (with an explicit exception for `file://` and localhost), `install --frozen` verifies the locked sources before it builds (or says that it
      verifies afterwards), `..` and absolute paths refused in a `rock_manifest`, `hecate package` removes `RELEASE` when tar fails, does not write
      through a symlink and applies the secret denylist to every packed directory, `%` refused in a project path on Windows; reproduce S8
      (exponential `contract diff` on a chain of `$ref`) and memoise if it is real.
- [x] `reactor`: safe file open (OQ-168, owner chose option 2, 2026-12-13): a primitive in `reactor.fs` that opens `relative` inside `root`; it refuses absolute names, `..`, NUL, `\`, `:` and Windows device names, resolves the real path and checks it against the root; the document states the check-then-open window honestly. The response helper (option 3) and the archive rule come after. Tests first; the router README points to it. Done: `fs.resolve_within`, `fs.read_file_within` (tests, README, changelog); the response helper and the archive rule are the Phase 4 item that follows.
- [x] `router`: decisions of OQ-84 (2026-12-13): wider property oracle, generated tests of `path.decode` and `path.split`, generated colliding tables for `ambiguous_route`, an adversarial table for slow matching, a ratio check of cost against path length, the missing table of the French guide. No input caps (the route table is written by the developer). Done: the properties (path decode/encode/split, dot segments, NUL), colliding tables, the adversarial deep table, the cost ratio; the French guide already has every table of the English one (checked page by page), so nothing was missing; `allow_field` removed and `strict_trailing_slash` added at the owner's request.
- [x] `doc`, `website`: the dependency page is public (user site, own section reachable from the download section, English and French, short thank-you) and lists ALL direct dependencies of every kind (Lua, rocks, C libraries, Rust crates, fonts, vendored browser libraries); a gate fails when one is missing (OQ-34). Done: the generated page moved to the user Reference (English and French) with the thank-you, linked from the download page; it lists the language, LuaRocks, luv, libuv, luafilesystem, lua-digest and each font family (`tools/lib/third_party_components.lua`); `gen-third-party-page` fails when a pin of `build_cli.lua` or a font family is missing.
- [x] `test`, `cli`, `doc`, `openapi`, `unicode`: test gaps of the Phase 3 packages (Phase 3 gate, test review, rows Q2-Q17): the real
      `project_environment` (absolute LuaRocks arguments, one real process), `doctor`, `completion`, `digest` backends, the `doc` and `contract`
      commands, `html.escape` (property test, done 2026-12-13) and `safe_write` (refuses a symlinked directory and `..`, done), property tests for the `openapi` diff
      laws (done) and for `unicode` normalisation (already in `robustness_test`) (`nfc(nfd(x)) == nfc(x)`, random code points), the drift guard of the compose example failing when the file is missing from the monorepo (done), `doctor` real probes and the `completion` commands (done 2026-12-13), at least one example in each `examples_test` (done 2026-12-14: `openapi`, `doc`, `cli`), the virtual clock in `serve_command_test` (already in place, 48d1910), the `digest` backend glue (a stand-in rock, 2026-12-14; the real-rock contract runs in CI). The `doc` command's real program is tested too (2026-12-14, stand-in `hecate.doc` in a child interpreter).
- [x] `doc`, `tools`: the rock `hecate-doc` ships its theme assets (found by the Phase 3 gate while gathering the facts of OQ-34): the packed rock of
      `0.1.0rc4` holds no file under `theme/assets`, so `theme.assets_directory()` points to a directory without `theme.css`, and
      `hecate doc build` of a project that installed the rock writes a site without styles, fonts, search script or diagrams (the CLI no longer embeds
      `hecate.doc`, and its bundle walks `.lua` files only). `gen-rockspecs` cannot express non-Lua files yet. Choose how the assets travel (installed
      files that `assets_directory()` finds, or generated Lua modules that carry them), then test: pack the rock, install it in a scratch tree, build
      a site, check that the CSS, the fonts and the scripts are in the output. Ships with the next release.
- [x] `website`, `tools`, `doc`: the dependency page becomes public, and a thank-you (owner request of 2026-12-13, on the item "Third-party dependencies page"; the page is `website/maintainer/` only today and lists no font). It moves to the user site, in its own section reachable from the download section, with a short, warm text that thanks the maintainers of what Hecate stands on (Lua, LuaRocks, libuv and `luv`, rustls, comrak, syntect, llhttp, the fonts STIX Two Text, Fira Sans and Fira Code, Mermaid, the Rust crates...) and keeps the list generated from the same sources (`gen-third-party-page`: add the fonts and the vendored browser libraries, which it does not read today, with their licences). English and French together, `check-translations`; the licence texts stay one click away. Done with the item above.
- [x] `release`: `0.1.0rc7` (owner action: the release is prepared and tagged by the owner): it carries the install fix (LuaRocks variables on the command line) and the development dependencies of a new project; then run the workflow `exit-criterion.yml` with its tag and `test` = true on Linux, macOS and Windows: all three green is the exit criterion of Phase 3 (the gate cannot be ticked before). Done: `0.1.0rc7-0` published (2026-12-14); the workflow `exit-criterion` found Linux and macOS green and Windows failing.
- [x] `cli`, `release`: `hecate install` on a clean Windows (found by the exit-criterion run on `0.1.0rc7-0`): the archive ships `lua55.lib` beside `lua55.dll` and `hecate.exe`, `build-cli` copies it, `hecate install` gives LuaRocks `LUA_LIBDIR` and `LUALIB` (config and command line) when the library is beside the executable, the end-to-end test of the native rock runs with the executable, the DLL and the library alone in a directory on Windows too, the install guide names the prerequisite (Visual Studio Build Tools and CMake, since `luv` is a source rock); then a release candidate and the workflow `exit-criterion` green on Windows. Done: #316 merged, `0.1.0rc8-0` published (2026-12-14), `exit-criterion` with `test` = true green on Linux, macOS and Windows (run 49288636086).
- [x] **Phase 3 gate**: verification of the phase, as described in [Phase gates](#phase-gates). Open
      questions to put to the owner before Phase 4: OQ-18 and OQ-45.

Exit: from a clean machine on each platform, `install → hecate new → hecate serve`
in under five minutes; tutorial reproducible verbatim.

## Phase 4 — Data access → `0.2.0`

- [x] `http`, `kernel`: a response helper that sends a file named by untrusted input from inside a root (OQ-168 option 3, on top of `reactor.fs.read_file_within`: content type, length, `Content-Disposition` with `filename*`), and the same rule for the names written into an archive. Owner, 2026-12-13: after the safe-open primitive; not blocking the Phase 3 gate. Done: `http.file.response` (type, length, `nosniff`, `Content-Disposition` with `filename*`, 404 for refused names, hidden segments and name-driven file system errors, `max_size`, sandbox policy for active types), the kernel returns it as any `Response`, and `reactor.fs.is_safe_name` is the rule for names written from an archive (no archive writer exists yet: apply it when one does). Deferred: the file is read whole (16 MiB default); streaming a large file in chunks, and a global bound on concurrent reads, need `reactor.fs` chunked reads and a measurement (check with the `reactor` benchmark scenarios).
- [x] `net`, `http`: the option `check_address(ip)` against requests to internal addresses (OQ-74, resolved by the owner on 2026-12-10; wanted before `0.1.0` final, so do it first if that release comes before the rest of this phase). `net.connect` and `net.connect_tls` call it on each resolved address before connecting to that address (an address it refuses is dropped; none left is a `TransportError` that names the refusal); `hecate.http.Client` takes the option and passes it on, so redirects are checked too; the pool reuses a checked connection without a new call. Tests first: a name resolving to a loopback address, a redirect to a private address, a literal IP host, a name resolving to a safe and an unsafe address; document it in the README and the client guide (SSRF, English and French).
- [x] Spike OQ-18 (Data Mapper versus Active Record prototypes; owner decision of 2026-12-10: it runs here, first, and the owner decides on its report), report submitted to the
      owner before any `orm` work. Done (2026-12-15): [report](spikes/OQ-18-orm-pattern.md), the owner decided Data Mapper on 2026-12-19 (OQ-18 resolved, ADR 0011 Accepted).
- [x] `sql`: driver interfaces, connection pool, transactions and savepoints, type
      mapping, instrumentation. **Also (from the `test` item, owner decision of 2026-11-16):** the database fixtures of
      `hecate.test`: a fixture that opens a transaction before each test and rolls it back after it (testing.md,
      "Fixtures"), built on the transactions and savepoints of this package, and the rule for parallel test runs that
      share a database (one schema per worker process, see `test.run_parallel`).
      **Also (from the `query` item, owner decisions of 2026-12-20, OQ-176 and OQ-177):** every translator calls
      `statement:check()` first (an incomplete statement is refused); each dialect enforces the type limits of its
      database (decimal precision, `varchar` length) and reports them in its descriptor, and may offer dialect-specific
      types; the contract of inline `constant` nodes in definitions (quote doubled, backslash per dialect, numbers
      written locale-independently, booleans per dialect, `??` of a raw default or check) with a golden test of hostile
      strings per dialect; the translators implement `hecate.query.Evaluator` and run
      `hecate.query.evaluator_conformance` in their tests ([ADR 0036](adr/0036-query-evaluators.md)); the descriptor
      reports transactional DDL. The branches of this phase built on the first version of `query` (`sql`,
      `postgresql`, `sqlite`) are updated by their runs to `query.relation`/`query.from` and `query.definition`.
- [x] `query`: relational-algebra query builder. The dialects are the translators of the `sql` item (ADR 0026), not of this one; the expression tree, the statements, the database-schema definition API and the evaluator interface are delivered (OQ-183 and OQ-174 to OQ-177 resolved by the owner on 2026-12-20).
- [x] `postgresql`: a binding of `tokio-postgres` in the package's own native crate
      ([ADR 0037](adr/0037-database-drivers-bind-rust-libraries.md)): SCRAM-SHA-256 with channel binding, TLS, prepared
      statements, COPY, LISTEN/NOTIFY, cancellation, implementing `hecate.sql`, keeping the behaviour decided in OQ-181. The
      driver written in Lua in pull request #347 is the reference for behaviour and tests, and is replaced.
- [x] `sqlite`: a binding of `rusqlite` (bundled SQLite) in the package's own native crate, one worker thread per connection woken through a loopback socket, short read-only statements run inline ([ADR 0038](adr/0038-sqlite-binds-rusqlite.md)), implementing `hecate.sql`. Delivered (it replaced a C binding of a vendored amalgamation first held by pull request #349); OQ-182 resolved by the owner.
- [x] `mysql` (ADR 0037: a binding of `sqlx` in the package's own crate; it replaced the Lua driver first held by pull request #356): MySQL and MariaDB protocol, `caching_sha2_password`, TLS. `mysql_native_password`, refused under OQ-45 by the Lua driver, is accepted with `sqlx` (owner decision, OQ-195).
- [x] `redis`: RESP3, pipelining, publish/subscribe, transactions. Delivered; deferred (README "Not yet"): Lua scripts helper, connection pool, cluster and sentinel, client-side caching. CI runs it against a `HECATE_REDIS_URL` service container once the `Example: crud` item adds the service containers.
- [x] `migration`: versioned, reversible migrations (the runner of `hecate.migration`: status, apply, rollback, checksums). The CLI integration is the next item. **Also (from the `query` item, OQ-176):** the migrations are written with `query.definition` (including `add_constraint` and `drop_constraint`); the order of the changes and their inverse (`down`) are this package's, and whether a migration runs in one transaction follows the transactional-DDL capability of the dialect descriptor (PostgreSQL, SQLite and SQL Server yes; MySQL and MariaDB commit at each statement: report which statements were applied and do not record the migration).
- [x] `cli`: `hecate migrate` (status, apply, rollback, new): reads the `migrations/` directory of the project and runs the `Migrator` of `hecate.migration` in the project's interpreter (`cli` does not depend on `migration`, owner decision of 2026-11-14). `migration` has no reactor dependency: the command opens the connection. Delivered; the integration test of the child program against a real driver came with the item "integration tests against every driver in CI" (`integration.yml`).
- [x] `orm`: data mapper, unit of work, identity map, associations, repositories. **Also:** the declaration of the mapping next to the entity (OQ-173, confirmed by the owner on 2026-12-31: a class-level `entity()` built with `hecate.schema` constructors, the mapping is read with `orm.of(Class)`, and `orm.relation(Class)` returns the closed, typed attribute references for queries, built with `query.relation`). **Also (from the `schema` review, OQ-99):** lazy associations must work with `Schema:represent`, which reads the own fields of an instance only and would lose a lazy `__index` field.
- [x] Example: `examples/crud` (PostgreSQL), integration tests against every driver in CI
      (service containers). **Also (from the `orm` review):** wire `sql.Instrumentation`
      into the connections the drivers hand out (today nothing calls `Instrumentation:measure`, so no statement is logged:
      `sql.query` at debug severity, parameters never logged), so that `logging.severity = debug` shows every statement of
      the ORM and the N+1 queries a developer did not expect; add a test that a repository query emits `sql.query`.
      Delivered: the wiring for the four drivers, `examples/crud`, and its tests and `hecate migrate` against PostgreSQL,
      MySQL, MariaDB and SQLite in `integration.yml`.
- [x] Benchmarks: database scenarios (single query, multiple queries, updates), compared
      with reference clients of other ecosystems (ADR 0014 performance condition). **Also:** measure again the
      class-bound build of `schema` (P5, about 1 µs per instance, kept in [Phase 2 benchmarks](reviews/phase-2-benchmarks.md))
      on a scenario that builds many instances per request.
      Results: [Phase 4 benchmarks](reviews/phase-4-benchmarks.md) (OQ-202).

- [x] Docker image `hecateframework/dev` (debian only; spec: versioning-and-distribution.md#docker-images, owner, 2026-12-01): the build
      image plus the development tools for dev containers (LuaLS, debugging tools, and the formatter once OQ-3 is
      resolved: if no formatter supports Lua 5.5 by then, ship without it and say so in the README). Same rules as the
      other images (`check-docker`, `docker.yml`, built when a release is published); the compose development file may
      then use it. Depends on the Docker images item and on OQ-3.

- [x] `tools`, `doc`, `query`, `core`: the complexity annotation ([ADR 0035](adr/0035-complexity-annotation.md), Accepted 2026-12-19, owner): the rule of `check-annotations` (grammar of the block, presence on every public function of the packages of its pilot table, first `query` and `core`), the "Complexity" row of the code reference extracted by `hecate.doc` from the description, the glossary rows, and the blocks of `query` and `core`. From the acceptance of the ADR every public function that is added or changed carries the block, in every package; the other packages are swept at the latest at their phase gate.
- [x] `query`: the `hecate.query.Evaluator` interface, `Plan` and the conformance suite of [ADR 0036](adr/0036-query-evaluators.md) (ADR 0036, Accepted 2026-12-19, owner), with `capabilities()` and the golden cases of the reference semantics. The `sql` translators implement the interface and run the conformance suite in the `sql` item, not in this one.

- [x] `tools`, CI: where security findings are shown and what they block (owner, 2026-12-28), written down as a rule in
      `docs/architecture/automation.md` and `SECURITY.md`, with the workflows adjusted:
      - on a pull request, a security tool fails the run, only for findings that the pull request introduces, so that its author
        fixes them;
      - on `main` and release branches, findings are reported to code scanning (visible to maintainers only), without failing
        the run or printing details; alerts are notified;
      - a release is blocked while a serious alert is open;
      - a new tool or rule runs on `main` first, and its old findings are cleared privately, before it runs on pull requests;
      - check what logs and artefacts publish (the input of a fuzzer crash in particular);
      - ordinary tests, leak tests included, fail everywhere; a leak that an outsider can trigger is handled as a vulnerability.
      Tools whose results code scanning can show are preferred (SARIF or CodeQL).
- [x] **Phase 4 gate**: verification of the phase, as described in [Phase gates](#phase-gates). **Also (from OQ-193):** measure the
      construction of value objects (`core`: `Date`, `Timestamp`) and the row copy of `sql.ResultSet`, the two largest costs of a
      large result that every driver shares ([spike](spikes/OQ-193.md)), and fix or defer what they show. **Also (from OQ-197):** if `sqlx` has released its TLS rework (its pull request
      4553), upgrade `hecate.mysql` so that `tls.ca_pem` replaces the system's authorities, as in `hecate.postgresql`.
      Done (2027-01-01): [report](reviews/phase-4.md); `sqlx` 0.9.1 was still the newest release, so the upgrade is a Phase 5 item.

Exit: `examples/crud` works unchanged on PostgreSQL, MySQL, MariaDB and SQLite.

## Phase 5 — Ecosystem expansion

- [ ] `cli`, `release`: distribution channels, after the archives and the packages of the `cli` v1 item (owner, 2026-11-25;
      all need something outside this repository: a repository, an account, a moderation queue or a certificate):
      Homebrew (a tap with a formula that points at the release), winget (the easiest for a Windows user:
      built in, `winget install`; a manifest proposed to `microsoft/winget-pkgs`, automated with `wingetcreate`), the AUR
      (`PKGBUILD`), signed apt, yum and apk repositories (keys and hosting), the macOS
      `.pkg` (needs signing and notarisation, an Apple account), a Windows installer. **Not wanted (owner):** AppImage,
      Flatpak, Snap, Scoop and Chocolatey (winget is enough for Windows). MacPorts only if someone asks. Also, with the
      Windows packaging work (OQ-207): only Linux keeps the `sqlite` module loaded while a worker thread runs; check
      that closing the interpreter at that moment is safe on Windows and macOS.
- [x] `security`: authentication (bearer tokens, JWT, sessions), authorisation
      policies, password hashing. Also (owner, 2027-01-01, OQ-206): a ready-made test in `net` that an address is internal, to
      give to `check_address`. JWT is verified with `HS256` and `EdDSA`; RSA and ECDSA wait on OQ-209, libsodium in images and
      binary rocks on OQ-210.
- [ ] `mongodb`: OP_MSG protocol, BSON, document mapper.
- [ ] `sqlserver`: TDS protocol.
- [ ] `template`: compiled templates with contextual auto-escaping.
- [ ] `websocket` (RFC 6455). **Also:** the upgrade takeover with the parser leftover offset, as decided in OQ-76 c (including
      `Connection: close` when an upgrade request is not upgraded, and a security review of that path); and the reader
      restructuring of OQ-70 (owner, 2027-01-01: done with this item): one task always reads each connection, so that a client
      that disconnects during an action cancels its request scope; a half-close does not cancel.
- [ ] HTTP/2.
- [ ] Further NoSQL drivers by demand (e.g. Cassandra/ScyllaDB CQL).
- [ ] `openapi`, `cli`: YAML output of the contract (OQ-137, owner decision of 2026-11-15), by demand: `hecate contract
      export --format yaml`, produced by a YAML library (a rock, never an emitter of our own). First a `Proposed` ADR for
      the dependency (licence, maintenance, Lua 5.5 support, handling of integers and floats, key ordering, quoting of
      strings such as `yes` or `1e3`); the owner accepts it. Deterministic output as for JSON, golden-file tests.

- [ ] `schema`: a decimal type for exact decimal numbers such as money, with a limit on decimal places (OQ-87: `multiple_of` takes integer divisors only; until then integers in minor units, or a string with a pattern).

- [ ] `schema`: a lazy form of `named` for a recursive schema without a class, only if someone needs it (OQ-89: `schema.of(Class)` already closes cycles).

- [ ] `cli`: the commands of `cli-and-packaging.md` that `hecate --help` does not list yet (Phase 3 gate, coherence row C12; no
      earlier item schedules them): `check` (format check, lint, LuaLS, configuration and route-table validation), `format`
      (waits for a formatter on Lua 5.5, OQ-3), `routes`, `repl`, `audit` (needs an advisory database), `publish`,
      `generate <kind> <name>` (scaffolds), `self update`; `migrate` belongs to the `migration` package (Phase 4) and
      `toolchain` stays later (owner direction of 2026-11-24, OQ-7). Each command follows the rules of the Phase 3 commands
      (`--help`, `--json`, exit codes), with tests first; the specification table gets its status cells at the same time.
      Also the `crud` project template of `cli-and-packaging.md`, and (Phase 4 gate, `migration` review) a lock against
      two concurrent `hecate migrate` runs (an advisory lock per dialect).

- [ ] `doc`: Pagefind search and the Lua 5.5 wasm component for runnable examples (ADR 0022, OQ-39; owner decision C of OQ-36: the in-house search index is what ships until then).
- [ ] `migration`, `cli`: a `hecate migrate` command that records a migration as applied without running it (OQ-191,
      owner decision of 2027-01-01): for the dialects without transactional DDL (MySQL, MariaDB), where a failed migration
      leaves statements applied that are then finished by hand. It records the identifier, name and checksum of the file,
      refuses a migration already recorded, and replaces the manual recovery of the guide `Migrate the schema`.

- [ ] `orm`, `query`, `sql`: profile the CPU time of the ORM (unit of work, translation of expression trees) and reduce
      it (OQ-202, owner decision of 2027-01-01). On the database scenarios it roughly doubles the CPU of a request that reads
      or writes 20 rows ([Phase 4 benchmarks](reviews/phase-4-benchmarks.md)). Also (Phase 4 gate, `sql` review): each
      translation builds a translator and its visitor closures (about 60 microseconds for a small selection).
- [ ] `http`, `reactor`: send a large file in chunks (Phase 4 gate, `http` review): `file.response` reads the file whole,
      and a file that grows during the read is refused only afterwards. Needs chunked reads in `reactor.fs` and a
      measurement.
- [ ] `redis`: Lua scripts helper, connection pool, cluster and sentinel, client-side caching (deferred by the Phase 4
      item of `redis`).
- [ ] `mysql`: take the `sqlx` release that replaces the system's authorities when `tls.ca_pem` is given (OQ-197;
      0.9.1 was still the newest release at the Phase 4 gate).
- [ ] `ci`: sanitizer, fuzz and leak coverage of the database drivers (Phase 4 gate, coherence review): the crates of
      `postgresql`, `mysql` and `sqlite` are not sanitized or fuzzed, and the nightly `--leaks` run does not cover the
      data packages.
- [ ] `core`: a lighter representation of value objects (Phase 4 gate, OQ-193): each instance costs three tables and two
      weak-keyed entries (about 4 microseconds for a `Timestamp` with its `Date`). Check that a class stays unforgeable
      (`is_instance_of`, `class_of`) and measure with `packages/core/benchmarks/value.lua`.
- [ ] `query`: an evaluator of the expression tree over Lua lists (OQ-185, owner, 2027-01-01: worth building;
      [measured](spikes/OQ-185.md)), implementing `hecate.query.Evaluator` with generated Lua source. First a `Proposed`
      ADR for where it lives (a package of its own is recommended), `NULL` and its ordering, arithmetic, typed values and
      rebinding of parameters.
- [ ] `orm`: writable associations (link writes and the foreign key of an assigned association), optimistic locking and
      an eager load in chunks (OQ-207, owner, 2027-01-02: needed, not by demand).
- [ ] `tools`, all packages: the complexity blocks of [ADR 0035](adr/0035-complexity-annotation.md) on every package
      that lacks them (`cli`, `config`, `container`, `doc`, `http`, `json`, `kernel`, `log`, `net`, `openapi`, `reactor`,
      `router`, `schema`, `test`, `unicode`, `unicode-data`), then `check-annotations` enforces them everywhere (owner,
      2027-01-02: a dedicated pull request, so that it does not flood the review of another one).
- [ ] **Phase 5 gate**: verification of the phase, as described in [Phase gates](#phase-gates). Open
      questions to put to the owner before Phase 6: OQ-7.
      Also (OQ-207): decide whether `query` refuses `rename` used as an operand (today `sql` refuses it at translation).

## Phase 6 — Lua 5.4 support

- [ ] Source lowering tool 5.5 → 5.4 ([ADR 0001](adr/0001-lua-5.5-as-sole-target.md)).
- [ ] CI matrix extended to 5.4; publication strategy for 5.4 artefacts (OQ-7).

- [ ] **Phase 6 gate**: verification of the phase, as described in [Phase gates](#phase-gates).

## Phase 7 — Code review and quality pass

- [ ] Simplify the dual-mode header of the example tests (`bookshelf_test`, `books_test`, `serving_test`, `hello_test`: `pcall(require, "harness.test")` and a fallback to `hecate.test`): the harness is deleted, so only the `hecate.test` branch runs. The tutorial page `your-first-project` (English and French) quotes the header and explains it, and `check-docs-examples` tests the quotation: change the files, the page and its French mirror together.
- [ ] Sweep the weak assertions of the older `schema` tests (several only assert that a call returned ok; the newer tests cover the same ground more strongly, OQ-99).
- [ ] Review all code, including `tools/`, for readability and quality: naming, function and
      module size, duplication, dead code, comment accuracy, consistency with
      [coding-standards.md](architecture/coding-standards.md) and the glossary.
- [ ] Use the SonarLint / SonarSource rule set as the quality reference (cognitive
      complexity, duplicated blocks, dead code, unused variables and parameters, empty
      or commented-out code, overly long functions and parameter lists). Adopting any
      Sonar tool or Lua analyser in CI is a new dependency and needs an ADR first;
      until then, apply the rules by review and, where cheap, as `lint` task rules.
- [ ] Simplify without changing behaviour: refactors are covered by the existing tests,
      and benchmarks confirm no hot-path regression.
- [ ] Re-run all reviewer agents (`/review-package`) on every package and record the
      findings fixed or deferred.

- [ ] **Phase 7 gate**: verification of the phase, as described in [Phase gates](#phase-gates).

Exit: every package reviewed, findings resolved or tracked in `docs/open-questions.md`,
CI green on the three platforms.

## Continuous

- Website: French translation kept in sync; further locales by contribution. **Rule for the French text (owner,
  2026-11-13):** translate a technical term only when it has a recognised French translation in common technical
  usage (*concurrence*, *requête*, *schéma*); keep in English the terms French developers use as they are (*framework*,
  *middleware*, *callback*, *thread pool*, *worker*, *runtime*); when in doubt, keep the English term. Applied from the
  next translation sync.
- Benchmarks published per release.
- `bench` summary: read the measurement lines whose label holds a number (`log/logger`: `enabled call, 3 fields`) and
  give `router/match` measurement lines instead of a table ([Phase 2 benchmarks](reviews/phase-2-benchmarks.md),
  "Found on the way").
- Benchmarks: the `validation` and `routing` scenarios of `benchmarks/README.md`; judge the `schema` finding P6 (`format`
  validators) again with `validation` ([Phase 2 benchmarks](reviews/phase-2-benchmarks.md)).
- Benchmarks: a micro-benchmark of the container service scope that the kernel dispatcher opens per request
  (`container:open_scope()` and its close, `packages/kernel/src/hecate/kernel/dispatcher.lua`), next to the `routing`
  and `validation` scenarios ([Phase 2 gate report](reviews/phase-2.md), row P6).
- `router`: index the affixed siblings of a node (by prefix or suffix) instead of scanning them, measured with
  `packages/router/benchmarks/match.lua` on a wide affixed fan-out ([Phase 2 review](reviews/phase-2-review-package.md),
  R-2).
- `reactor` `offload`: measure the memory a call leaves in the Lua state of its pool thread, then decide on a collection
  step after each call (`collectgarbage("step")`, or a full collection past a threshold) with `reactor/offload`
  ([Phase 2 review](reviews/phase-2-review-package.md), RE-4).
- `kernel`: a fast path for an `Accept` field of one range without parameters, judged with the `kernel-json`
  scenario ([Phase 2 review](reviews/phase-2-review-package.md), K-14).
