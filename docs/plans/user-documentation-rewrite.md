# Plan: rewrite the documentation as a learning path

Status: **proposed, waiting for the owner's answers** (section 6). Nothing in this plan is implemented.

Origin: the owner's review of the website (pull request 240, 2026-12-01). The findings, in short: the home page does
not send a newcomer anywhere useful; the tutorial runs a repository example from a source checkout, which is
off-topic for someone who wants to learn the framework; the guides answer narrow questions out of context; the
examples demonstrate calls instead of solving a problem; protocols are discussed before they are introduced.

Principle: **quality matters much more than quantity.** Fewer pages, each one complete for the question that brings
a reader to it.

## 1. The reader's journey

The site follows the questions a newcomer asks, in the order they arise. Each part answers one question, and ends by
opening the next one.

```mermaid
flowchart TD
    A["1. Discover<br/>What is it, what need does it answer?"] --> B["2. Start<br/>How do I create my own project?"]
    B --> C["3. Make it serious<br/>It runs. How do I build something real?"]
    C --> D["4. Handle real traffic<br/>Forms, files, streams, other services"]
    D --> E["5. Ship it<br/>Limits, TLS, containers, several processes"]
    E --> F["6. Concurrency and processes<br/>Deadlines, CPU-bound work, child processes"]
    F --> G["7. Down to the network<br/>TCP, UDP, TLS, protocol essays"]
```

Parts 1 to 3 are the beginning and are read in order. From part 4 on, a reader jumps to the question they have;
the parts are ordered by *when* the question usually appears and by *how niche* it is, so the end of the site holds
the advanced and rarely visited topics. Nothing is hidden: it is only later.

## 2. The structure

The user site becomes one continuous **Guide**, followed by the **Reference** and the **Glossary**. The separate
Tutorials, How-to and Explanation sections disappear: a guide page explains the concept it needs, shows it, then
solves the problem. This departs from the Diátaxis split of ADR 0012, which the owner has to amend (question 1).

Every page of a part is listed below with the existing material it absorbs.

### Part 1. Discover

- *What hecate is and the need it answers* (new): the problem, the idea (declare a route and its schemas once;
  validation, contract, documentation and tests follow), what it is not. Absorbs the principles of the home page.
- *Key concepts* (new): the five ideas, each with a diagram and a few lines: the contract, the request's path,
  concurrency that reads like sequential code, errors as problem details, configuration and modules. Absorbs
  `life-of-a-request`, and the introductions of `schemas-and-contracts`, `concurrency-model`, `object-model`.

### Part 2. Start

- *Install hecate* (`install-hecate`).
- *Create your first project* (replaces the `your-first-api` tutorial and `create-and-run-a-project`): from an empty
  directory, file by file, ending with a running server and a `curl` call. This is the start of the running example
  (section 4).
- *Anatomy of a project* (new): what each file and folder is for, as a diagram.
- *Test it* (the basics of `test-an-application`).

### Part 3. Make it serious

A short signpost page (what a real application needs, and where each need is answered), then, in this order:

- *Validate input* (`validate-with-schemas`), then *answer errors properly* (`map-domain-errors-to-problem-details`).
- *Configure the application* (`configure-an-application`), then *log what happens* (`log-structured-records`).
- *Structure a growing application* (`build-an-application`, with the introduction of `use-the-container`).
- *Publish the contract* (`serve-and-export-the-contract`).
- *Before going to production* (`before-going-to-production`): the checklist, linking to every part-5 page.

### Part 4. Handle real traffic

`route-requests` (in depth), `serve-http`, `filters` (authentication, CORS), `encode-and-decode-json`,
`handle-forms-and-multipart`, `stream-http-content`, `use-the-http-client`, `use-the-container` (in depth),
`document-your-project` (today in the reference section).

### Part 5. Ship it

`http-limits-timeouts-and-tls`, `deliver-to-a-server`, `run-with-docker-compose`,
`render-the-contract-with-docker-compose`, `multi-process-deployment` (with the explanation `multi-process-serving`
folded in).

### Part 6. Concurrency and processes

`concurrency` (preceded by the explanation `concurrency-model`), `deadlines-and-cancellation`,
`offload-cpu-bound-work`, `run-processes-and-pass-connections`.

### Part 7. Down to the network (advanced)

`connect-and-serve-over-tcp`, `udp-pipes-and-dns`, `tls-client-and-server`, `normalise-unicode-strings`, and the
essays that today live under explanation: the HTTP message model, the transport model, TLS trust and security, the
object model. These are the pages that may be read by a few people only; they must still be complete (section 3).

**Reference and Glossary** stay as they are (CLI, schema keywords, configuration keys, error codes, the generated code
reference, theme tokens), plus the glossary. The home page and the guide index link to them.

**Maintainer site.** Same rules. It is small today (architecture and layers, measure performance); it gets the same
treatment when the user site's pilot is approved.

## 3. Rules every page follows

1. **One question per page, answered completely.** After reading the page, the reader has the whole picture of that
   question, not one isolated fact.
2. **Start easy, climb.** The first screen is understandable to a newcomer. Hard ideas come after the easy ones, never
   before. A protocol or a mechanism is *introduced*: what it is, why it exists, how it works, in plain words, even
   if that takes an essay. The explanation sits on the page, not behind a link.
3. **Repeat on purpose.** When a page touches a concept explained elsewhere, it carries a short block: two or three
   sentences that explain the concept, then "See more", naming what the other page adds (not a bare link). The reader
   is teased toward depth and never has to leave to understand the current page.
4. **Keep the thread.** Each page ends with "Going further": the next questions of the same category, each in one line
   saying what it answers. Pages in a category link forward (more advanced) and back (what this builds on).
5. **Code that solves the reader's problem.** An example is something a reader could paste into a real project in
   answer to the question they came with. It continues the running example (section 4); it does not demonstrate an
   API in isolation.
6. **Print what a human wants to see.** When a snippet prints, it prints the data being worked on, in a shape that
   shows its structure (a decoded request body, the validation problems, the response). Never a bare `true`, never a
   line that only proves the code ran. Each printed result is followed by the sentence that says what to notice.
7. **Diagrams where the idea is structural.** A Mermaid diagram for flows, layers, lifecycles, sequences and state;
   then a precise text that says what the diagram cannot. The diagram may simplify, the text may not.
8. **Few tables.** A table only for short, parallel facts (a key and a one-word value). Comparisons with sentences in
   the cells become prose or a list with a short lead-in per item.
9. **No version line.** The pages no longer say which hecate or Lua version they cover (section 5, step A).
10. **Glossary terms at first use**, with a one-line gloss for the beginner, as `docs/glossary.md` requires.

A page template (question, short context for a beginner, steps with the running example, what the output means,
"Going further") is written once, in `website/CLAUDE.md`, so the rules above are applied the same way everywhere.

## 4. A running example

All parts 2 to 5 build one small application, so a reader can follow along and every snippet has a home. The
proposal is a **bookshelf** API (books, authors, a few relations): its data has enough structure to be worth printing,
and it is familiar. It lives in `examples/bookshelf/`, one directory per stage (`01-first-project`, `02-validated`,
...), each tested by the existing `check-docs-examples` mechanism, so that the snippets in the pages stay true.

`examples/hello` stays as the minimal example of the repository (the page "Anatomy of a project" can point to it).

## 5. How the work is staged

Each stage ends with the owner's review before the next one starts. Nothing is rewritten at scale before the style is
approved.

- **A. Quick fixes (small, mechanical).**
  The home page gets "Start here" as its first and primary action, leading to the guide, and the principles shrink to
  what the new Part 1 page will say. Remove the version lines: the `hecate:` and `lua:` front matter keys and the
  "written for hecate 0.x and Lua 5.5" sentences (39 English pages carry the sentence; the French pages and the
  maintainer site too). The generator keeps the ability to show a version, the pages stop using it.
- **B. Decisions and skeleton.**
  Amend ADR 0012 and `documentation.md` (merged Guide section), set the section order and navigation, write the page
  template in `website/CLAUDE.md`, move the existing pages to their new place without rewriting them, and make the
  home page and the guide index follow the seven parts. Links are kept working (`check-links`).
- **C. Pilot.**
  Write Part 1, Part 2 and two Part 3 pages for real, with the running example (`01` and `02`). The owner judges the
  style and the depth here, on a small amount of text. Adjust the rules, then continue.
- **D. Parts 3 to 7, one part at a time.**
  Each part: rewrite its pages (reusing the substance of the existing ones), add the examples and diagrams, check the
  examples, ask for review. Part 7 essays come last.
- **E. Maintainer site.** The same rules applied to its pages.
- **F. French.** A part is translated only after its English version is approved. While a part is being rewritten, its
  stale French pages are removed, so the site falls back to the English page (the generator already does it for a
  missing page); `check-translations` stays green because a missing page is only listed by `--missing`.

Estimated size: parts 1 and 2 (the pilot) are 5 to 6 new pages. Parts 3 to 7 reuse 30 existing pages, each rewritten
rather than copied, plus the new signpost pages. That is a large body of work and it is not rushed: the stages above
are the checkpoints.

## 6. Questions for the owner

1. **Structure.** Do you confirm the merged **Guide** (seven parts) followed by Reference and Glossary, with the
   Tutorials, How-to and Explanation sections dissolved? It requires amending the Accepted ADR 0012 (Diátaxis).
   Recommendation: yes, in place, recorded in `docs/open-questions.md`.
2. **Running example.** Is a bookshelf API (books, authors) a good domain? Any domain with a few related entities will
   do.
3. **Installation.** The `hecate` executable has no published release yet (OQ-149 is decided, the first release is
   not made), so "Install hecate" can only describe building from source today. Recommendation: write the
   installation page for the release archives and keep one clearly marked block for the build-from-source route until
   the first release exists.
4. **French meanwhile.** Is the fallback to the English page acceptable while a part is rewritten?
5. **Pilot scope.** Is "Part 1, Part 2 and two Part 3 pages" the right amount to judge the style on, before the
   mass rewrite?
6. **Version badge.** Remove the version lines from the pages, as planned, and keep the capability in the generator
   for the day documentation is versioned?
