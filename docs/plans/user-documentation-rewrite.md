# Plan: rewrite the documentation as a learning path

Status: **finished (approved by the owner on 2026-12-01; every stage, A to F, is done).** The owner approved the pilot
on 2026-12-02 and asked for the rest. The owner's answers are recorded in section 6. Later changes are outside this plan:
the site was split into two trees, `website/user/` and `website/maintainer/` (OQ-144), and the rules of the pages are
kept in `website/CLAUDE.md`. Where this plan mentions "the maintainer site" or a single `website/` tree, read the two
trees. This plan is kept as history.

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
7. **Diagrams, early and often.** Do not hold back: a Mermaid diagram wherever a mechanism, a flow, a layering, a
   lifecycle or a relation is easier to see than to read, and from the first pages of the guide. A diagram is
   *illustrative*, not exhaustive: it may simplify and leave details out. It must stay readable in a narrow viewport
   (few nodes, short labels, top-to-bottom flow). The text that follows completes it, precisely, with what the
   picture cannot say.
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

## 6. The owner's decisions (2026-12-01)

1. **Structure.** Confirmed: the merged Guide in seven parts, then Reference and Glossary. ADR 0012 is amended in place
   in stage B, and the decision recorded in `docs/open-questions.md`.
2. **Running example.** The bookshelf API, unless something closer to Lua or to the framework itself turns out better
   while writing part 2.
3. **Installation.** Write "Install hecate" as if a release existed (release archives); no build-from-source block.
4. **French.** The fallback to the English page while a part is rewritten is accepted.
5. **Pilot.** Parts 1 and 2 plus two Part 3 pages.
6. **Version lines.** Removed from the pages; the generator keeps the ability to show them.
7. **Diagrams.** More of them, introduced early, illustrative and narrow-viewport friendly (rule 7).
8. **Staging.** A to F as written, with a review at the end of each stage.

## 7. Progress

- **A. Quick fixes: done.** The home page leads with "Start here" (the tutorials section until the guide exists);
  the `hecate:` and `lua:` front matter keys and the "written for hecate 0.x and Lua 5.5" sentences are gone from the
  English and French pages of both sites.
- **B. Decisions and skeleton: done.** ADR 0012 and `documentation.md` amended; `website/CLAUDE.md` and `OUTLINE.md`
  updated. The user site is organised as `guide/<part>/` (seven parts, each with an `index.md`, ordered by `order`), all
  existing pages moved without rewriting, in English and French; links, the tests and the Docker Compose files that name
  them follow; the top navigation is Guide and Reference. The strict build of both sites passes.
- **C. Pilot: done, waiting for the owner's review.** Part 1 ("What is hecate?", "Key concepts", with the two
  existing pages lightly edited), Part 2 ("Create your first project", "Anatomy of a project", "Everyday commands",
  light edits to install and test) and two Part 3 pages ("Validate values with schemas", "Map domain errors to
  problem details", fully rewritten), with the tested projects `examples/bookshelf-first-project` and
  `examples/bookshelf-validated` (flat names, because the `test` task takes one directory level). The French copies
  of the rewritten and stale pages are removed (fallback to English). Known limits: the scaffold's comments are
  rewrapped to 80 characters in the example (`check-examples`), so the generated files differ from the tutorial only
  there; `hecate install` output is not quoted; contract tests are described as planned.
- **D. Parts 3 to 7: done.** Every part is written to the page rules; new tested projects `bookshelf-configured`,
  `-structured`, `-traffic`, `-shipped`, `-concurrent`, `-network`; `typecheck` checks each project in its own workspace.
- **E. Maintainer site: done**, with the hand-written pages of the reference.
- **F. French: done.** Every guide page, the reference pages and the maintainer pages are translated against the final
  English; `check-translations` passes. The titles used as link text between French pages were chosen by different
  translators: harmonise them when a page is next edited.
