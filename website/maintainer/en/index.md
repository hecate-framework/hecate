---
description: Documentation for the people who change hecate itself - how the project is organised, where its specifications, decisions, roadmap, open questions and reviews live, how performance is measured, and how to start contributing.
---

# hecate for maintainers

*I want to change hecate. Where do I start, and where is everything written down?*

This site is for the people who work on hecate itself: they fix a package, implement the next item of the roadmap,
review a change, or decide how the framework should evolve. It explains how the project is organised and why, and it
gives the design documents, which are the source of truth the code follows.

If you build an application with hecate and never change the framework, you are in the wrong place. The
[user site](../../user/en/) has the guide, the reference of the public API and the glossary.

## Start here

Read these in order. Each takes a few minutes.

1. [Architecture and layers](explanation/architecture-and-layers.md): how the packages are divided, why a package may
   depend only on lower layers, what the native code is for, how a request travels through the framework and what
   happens at boot. This is the picture everything else hangs on.
2. The [architecture specifications](architecture/index.md): one document per area (object model, concurrency,
   networking, HTTP and routing, schemas, configuration, testing, documentation, tooling). Start with the overview, then
   open the one for the package you will touch.
3. The [architecture decision records](adr/index.md): why the choices were made, and which are binding.

## Where the project stands

hecate is at version 0.1.0 (Lua 5.5). Phases 0 to 3 of the roadmap are done, and each ended with a gate whose report is
in the [reviews](reviews/index.md): the runtime, the HTTP stack, the router, schemas, the container, configuration, the
kernel, OpenAPI contracts, the test framework, the documentation generator and the `hecate` command exist and are tested
on Linux, macOS and Windows. Phase 4, data access (drivers, query builder, ORM, migrations), is written and ships with
0.2.0, after its gate. Check the [roadmap](roadmap.md) for the exact state, as it is the authority.

## What is on this site

```mermaid
flowchart TD
    V["Why<br/>ADRs, open questions"] --> S["What<br/>architecture specifications"]
    S --> R["When<br/>roadmap"]
    R --> C["Is it done?<br/>reviews"]
    S --> E["How it is built<br/>architecture and layers"]
    E --> P["How fast<br/>measure performance"]
```

The five pages that come from the `docs/` directory of the repository are generated at each build: never edit them
here, edit the source in `docs/`.

- **Architecture specifications** ([architecture](architecture/index.md), from `docs/architecture/`) say what each area
  does and how: the object model, the reactor, the network stack, HTTP and routing, schemas and contracts, the
  container, logging, configuration, testing, documentation, the command line, versioning, coding standards, the
  automation of the repository and the way work is delegated to agents.
- **Architecture decision records** ([ADRs](adr/index.md), from `docs/adr/`) record one decision each: the context, the
  decision and its consequences. An `Accepted` ADR is binding. A `Proposed` ADR is the working hypothesis: implement it
  as written and record any problem you find in the open questions.
- **The roadmap** ([roadmap](roadmap.md), from `docs/roadmap.md`) lists what is built, in which phase, and the exit
  criteria of each phase. Every phase ends with a gate that verifies the phase before the next one starts.
- **The open questions** ([open questions](open-questions.md), from `docs/open-questions.md`) hold what nothing decides
  yet: decisions waiting for the project owner, research to do and known limitations. When the design is silent,
  record the question there and proceed with the most conservative option.
- **The reviews** ([reviews](reviews/index.md), from `docs/reviews/`) are the reports of the phase gates and of the
  package reviews, with the disposition of each finding.

Three pages are not copied from `docs/`:

- [Architecture and layers](explanation/architecture-and-layers.md), the overview above.
- [Measure performance](how-to/measure-performance.md): how the benchmarks are run, read and compared with a base.
- Third-party dependencies: what hecate uses that it did not write, with the version and licence of each item, is a public page of the user site (Reference, `website/user/en/reference/third-party-dependencies.md`). It is generated from the rockspecs, `Cargo.lock`, `VENDORED.md` and `tools/lib/third_party_components.lua`.

## How to start contributing

Everything below is stated by `CLAUDE.md` at the root of the repository, which is the first file to read, and by the
documents it points to.

1. **Read `CLAUDE.md` and `docs/glossary.md`.** `CLAUDE.md` gives the sources of truth in order of precedence (accepted
   ADRs, then the specifications, the package READMEs, the roadmap and the target developer experience), the
   non-negotiable rules and the definition of done. The glossary is the mandatory vocabulary: hecate says `future`
   and not `promise`, `fork` and `join` and not `spawn` and `all`.
2. **Respect the rules.** The code is Lua 5.5 only, with no implicit global, and English everywhere in the repository.
   A package depends only on packages of a lower layer. No third-party dependency is added without an ADR (see the third-party dependencies page of the user reference). Every
   public API carries LuaLS annotations, which feed the generated reference.
3. **Pick one item.** Take the next unchecked item of the roadmap, or the one you were given. Read its specification,
   the README of the package and the ADRs they cite. If the item needs a decision that is missing, record it first:
   a new ADR with the status `Proposed`, or an entry in the open questions.
4. **Write the tests first, then the code.** Tests run under `hecate test`: `lua tools/run.lua test <package>` runs those
   of one package. Run the gates before you push: `lua tools/run.lua lint`, `typecheck` (after `setup-luals`) and the
   checks of the catalogue (`lua tools/run.lua --list`); `affected --base origin/main` tells which packages a change
   reaches.
5. **Finish the job.** The definition of done includes the tests, the annotations, the reference and the package README,
   the `CHANGELOG.md` entry under `[Unreleased]`, and the benchmarks when a hot path changes.
6. **Work on a branch and open a pull request.** Commits follow Conventional Commits scoped by package, for example
   `feat(router): ...`. Follow the CI on Linux, macOS and Windows and fix what fails. Never push to `main`, never
   force-push, never tag.

```mermaid
flowchart TD
    A["Pick a roadmap item"] --> B["Read the spec,<br/>the README, the ADRs"]
    B --> D{"Decision<br/>missing?"}
    D -- yes --> E["Write an ADR (Proposed)<br/>or an open question"]
    D -- no --> F["Tests first,<br/>then the code"]
    E --> F
    F --> G["Gates: lint, typecheck,<br/>tests, checks"]
    G --> H["Docs, README,<br/>CHANGELOG"]
    H --> I["Branch and<br/>pull request"]
    I --> J["CI on three platforms,<br/>owner merges"]
```

Some decisions belong to the project owner only: promoting an ADR to `Accepted`, adding a third-party dependency,
freezing a public API, tagging a release, publishing, resolving the open questions that need a decision, and merging
into `main`. When your work reaches one of these, write down what is needed and stop there.

Most of the work is done with agents, one specialist per package, plus reviewers for architecture, terminology, API,
developer experience, tests, performance, security, native code and portability. Sessions usually run in Claude Code
cloud sessions on Linux, and long work is cut into resumable steps by the *relay* (`.claude/commands/relay.md`, with a
`HANDOFF.md` note on the branch). macOS and Windows are checked by the CI of the pull request. The specification is
[AI-assisted development](architecture/ai-assisted-development.md).

## Going further

- [Architecture and layers](explanation/architecture-and-layers.md): the next page to read, the map of the packages.
- [Measure performance](how-to/measure-performance.md): what to do when your change touches a hot path.
- [The overview of the architecture](architecture/overview.md): the layers graph generated from the rockspecs, the native
  code policy, the request lifecycle and the boot sequence.
- [The roadmap](roadmap.md): which item to take next.
- [The user site](../../user/en/): what the people who use your work read, and the vocabulary they meet.
