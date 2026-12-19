# 0035 — Complexity annotation of public functions

- **Status:** Proposed
- **Date:** 2026-12-19
- **Deciders:** project owner (proposal of 2026-12-19); to be accepted by the owner
- **Packages:** all (pilot: `query`, `core`), `doc`, `tools` (`check-annotations`)
- **Related:** [coding-standards.md](../architecture/coding-standards.md#documentation-in-code), [ADR 0018](0018-error-signalling.md), [ADR 0036](0036-query-evaluators.md), OQ-184

## Context

A caller who chooses between two ways of doing the same thing (a `selection` before a `join` or after it, a `Channel` or a
`Mutex`, decoding a whole body or streaming it) has no way to see what each costs. The owner proposed on 2026-12-19 an
indicator on every public function giving its time and space complexity, so that the documentation helps to choose.

The owner's criteria (same date):

- the indicator must be **meaningful for the caller**: `n` is named explicitly each time, and is usually the size of the
  input or of the output;
- data the caller cannot see (neither an argument nor a result) is not counted; if it matters to the caller, the prose of
  the function says so;
- the cost of an external system is not estimated: a function that sends a query to a database and returns a list of
  tuples is `O(1)` in time and `O(n)` in space, `n` being the number of tuples returned;
- whether to state the worst case, the amortised case or both is not settled.

Constraints of the repository:

- The reference pages are generated from the LuaLS export (`lua-language-server --doc`; owner decision of 2026-10-13: no
  annotation parser of our own, coding-standards.md "Annotations for the reference").
- Measured on 2026-12-19 with the pinned LuaLS: an unknown tag such as `---@complexity time O(n)` raises no diagnostic
  **and is absent from the JSON export** (neither `desc` nor `rawdesc` carries it). A line of the description, on the other
  hand, is kept verbatim in `rawdesc`.
- Vocabulary: *time complexity* and *space complexity* in the sense of Cormen, Leiserson, Rivest and Stein,
  *Introduction to Algorithms*, chapter 3 (asymptotic notation) and chapter 17 (amortised analysis).

## Options considered

1. **A LuaLS tag `---@complexity ...`.** Natural next to `---@param` and `---@return`. Consequences: LuaLS drops it, so the
   reference generator would have to read the sources itself (an annotation parser of our own, against the decision of
   2026-10-13) or the page could not show it.
2. **A fixed last line of the description, `Complexity: time O(...), space O(...); n = ...`.** Consequences: survives in
   `rawdesc`, so the existing export carries it; the theme extracts it from the description with one pattern; `check-annotations`
   checks the line with a regular expression over the comment block. It reads as prose in an editor. The grammar is ours, so it
   can be turned into a real tag later if LuaLS ever exports unknown tags.
3. **Free prose in the description.** Consequences: nothing to maintain, nothing to check, nothing to compare between functions.
4. **A table per package, outside the code.** Consequences: drifts from the code at the first change; rejected for the same reason
   as any documentation kept apart from the function it describes.

## Decision

- Every public function and method of a package that has joined the pilot carries one line at the end of its description:

  ```lua
  --- Returns the tuples sorted by `keys`.
  --- Complexity: time O(n log n), space O(n); n = number of tuples.
  ---@param tuples table
  ---@return table
  ```

- Grammar: `Complexity: time <bound>, space <bound>; <variable> = <meaning>[, <variable> = <meaning>].` A bound is `O(1)`, `O(n)`,
  `O(n log n)`, `O(n * m)` and so on. Every variable that appears is defined on the line. `O(1)` is written, not omitted.
- What is counted: the operations the function performs itself, as a function of quantities the caller can see (arguments,
  results, the documented state of the receiver). Not counted: the work of a database, a peer or the operating system, and the body
  of a callback. A function that calls a callback says how often in its prose ("calls `fn` once per item") when that matters;
  the line itself counts the calls as steps of cost `O(1)`. Space counts what the function allocates and keeps, including its
  result.
- One figure per resource. It is the **worst case** unless the bound is followed by a qualifier: `amortised` or `expected`
  (`time O(1) amortised`). When the two differ in a way that matters to the caller, the prose of the function says so. (The
  owner has not settled "both"; OQ-184 asks; this is the conservative reading.)
- Introduction: a pilot on `query` and `core` (the pull request that accepts this ADR), then one package after the other in
  the order of the roadmap. `check-annotations` checks the grammar of the line, and its presence, for the packages listed in
  its pilot table, until the list is every package.
- `hecate.doc` renders the line as a distinct "Complexity" row of the reference of a function, extracted from the description.
- Glossary: *time complexity* and *space complexity* (reference above) are added to `docs/glossary.md`.

## Consequences

- Easier: a caller compares two functions by one line; the reviewer sees a cost change in the diff; the reference has a uniform row.
- Harder: every public function needs a line that must stay true. A wrong claim is worse than none, so a function whose cost is
  not known is measured first.
- To do: pilot in `query` and `core`; the extraction in `packages/doc`; the rule in `tools/lib` (`check-annotations`); the
  glossary rows; one roadmap item per later package (a sweep, like the annotation sweep).

## Verification

- `check-annotations` fails on a missing or malformed line in a pilot package.
- Where a bound is cheap to measure, a unit test doubles `n` and checks that the time grows by the stated factor within a margin
  (optional, `tests/unit/complexity_test.lua` of the package); a benchmark scenario can back a claim.
- The reference check of `website.yml` fails when a pilot function has no "Complexity" row.
