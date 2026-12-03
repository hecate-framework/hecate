# bookshelf (traffic)

The bookshelf API after the guides of the part "Handle real traffic". It continues `examples/bookshelf-validated`.

```sh
hecate test
hecate serve --env development      # http://127.0.0.1:8080
hecate run tour/routes.lua          # one script per guide page (see tour/)
hecate doc build --audience=user --audience=maintainer
```

| Route | What it does |
|---|---|
| `GET /health`, `GET /me` | a liveness probe; the user the bearer token names |
| `GET /authors`, `POST /authors`, `POST /authors/form` | lists and adds authors (JSON, or an HTML form) |
| `GET /authors/{id}`, `GET /authors/{id}/books` | shows an author, and the books of the author |
| `GET /books`, `POST /books`, `GET /books/{id}` | lists (filtered), adds and shows books |
| `GET /books/export` | streams the catalogue, one JSON object per line |
| `POST /books/import` | reads a stream of JSON lines, reports each refused line |
| `PUT /books/{id}/cover`, `GET /books/{id}/cover` | uploads (multipart) and downloads a cover |
| `GET /books/{id}/details` | the book with what another service knows about its ISBN |

Writing routes need `Authorization: Bearer s3cret` (a demo token). The other service is `LOOKUP_URL`
(`bookshelf.fake_lookup` stands in for it in the tours and the tests).

`src/bookshelf/services.lua` is the composition root of the container. `tour/` holds the scripts whose printed results
the guides show; the repository checks them in CI (`lua tools/run.lua test examples/bookshelf-traffic`).
