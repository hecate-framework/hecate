# bookshelf (first project)

The bookshelf API at the end of the guide "Create your first project": the project that `hecate new bookshelf` writes, with its `items` resource
turned into `books` (an id, a title and the name of the author).

```sh
hecate install
hecate test
hecate serve --env development      # http://127.0.0.1:8080
hecate contract export --output=openapi.json
```

| Route | What it does |
|---|---|
| `GET /health` | answers `{"status":"ok"}` |
| `GET /books` | lists the books |
| `GET /books/{id}` | shows a book, or answers a `404` problem |
| `POST /books` | adds a book, or answers a `422` problem |

The books live in memory: they are lost when the application stops.
The next stage, with constraints, a filter, authors and domain errors, is
`examples/bookshelf-validated`.

The repository runs the tests of this project in CI
(`lua tools/run.lua test examples/bookshelf-first-project`); the guide includes
its files verbatim.
