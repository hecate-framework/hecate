# bookshelf (validated)

The bookshelf API after the guides "Validate input with schemas" and "Answer
errors with problem details". It continues `examples/bookshelf-first-project`.

```sh
hecate test
hecate serve --env development      # http://127.0.0.1:8080
hecate run tour/violations.lua     # what the schemas refuse (see also tour/*.lua)
```

| Route | What it does |
|---|---|
| `GET /health` | answers `{"status":"ok"}` |
| `POST /authors`, `GET /authors` | adds and lists the authors |
| `POST /books` | adds a book: a title of 1 to 120 characters, an ISBN-13, an author, an optional year from 1450 to 2100 |
| `GET /books` | lists the books, filtered by `author_id` and `from_year`, at most `limit` (default 20, at most 100) |
| `GET /books/{id}` | shows a book |

The answers for a refused request are problem details (RFC 9457): `422` for
content or a query that breaks the contract, `404` for an unknown book, `409`
for an ISBN already on the shelf (`DuplicateIsbn`) and `422` for an unknown
author (`UnknownAuthor`).

`src/bookshelf/catalogue.lua` is the domain: it knows nothing about HTTP and
raises problems. `tour/` holds the scripts whose printed results the guides
show; the repository checks them in CI
(`lua tools/run.lua test examples/bookshelf-validated`).
