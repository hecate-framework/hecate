# Agent context — `website/`

Agents: `docs-writer` (English source), `translator-fr` (French).

- Structure (ADR 0012, amended 2026-12-01): the user site is one **Guide** in seven parts that follow the questions a
  learner asks (discover, start, make it serious, handle real traffic, ship it, concurrency and processes, down to the
  network), then the Reference and the Glossary. Plan and page rules: `docs/plans/user-documentation-rewrite.md`.
  See `OUTLINE.md`.
- Two trees, one per audience: `user/` and `maintainer/` (OQ-144). In each, `en/` is the source and `fr/` mirrors its tree; each translated page has front matter
  `source_hash: <hash>`, the hash of the content of the English page it translates (a content hash, not a commit: a squash
  merge cannot break it). After translating, run `lua tools/run.lua check-translations --stamp <french page>`; never
  write the hash by hand and never stamp a page that does not match the English one yet.
- `*/reference/<package>/**` and the pages `reference/error-codes.md` and `reference/configuration-keys.md` are generated
  (`gen-reference`, `gen-error-codes`, `gen-config-reference`, `hecate doc`) and git-ignored: never edit them by hand.
  The other pages of `reference/` (`index.md`, `glossary.md`, `schema-keywords-and-formats.md`) are hand-written.
- Code samples are included from tested files (`packages/<name>/examples/`,
  `examples/`), never written inline when they exceed a few lines.
- Code examples follow the two rules of `docs/architecture/documentation.md`, "Code examples": no line holding a
  comment is longer than 80 characters (`check-examples`), and what a line prints is written in a `-- Prints:` block
  directly under that line, never gathered at the end.
- Each page front matter: `description` and `order` (its place in its part); `title` only to override the navigation label
  (the page title is the `#` heading). No `hecate` or `lua` version keys, and no sentence saying which versions a page
  covers: only one version exists, and the documentation will be versioned as a whole later.
- A guide page follows the rules of the plan, section 3: one question answered completely, easy first, concepts
  explained on the page (with a short "See more" that says what the other page adds), code that continues the running
  bookshelf example, prints that show the data, Mermaid diagrams (illustrative, narrow, completed by the text), few
  tables, and a closing "Going further" that names the next questions of the same part.
- Use glossary vocabulary; link the first occurrence of a term to the glossary page.
- After adding a page: update `OUTLINE.md` and regenerate `llms.txt`.
