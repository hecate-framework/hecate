# crud

An application over a database: authors and their books, with `hecate.orm`, `hecate.migration`, transactions and
pagination. It runs unchanged on PostgreSQL, MySQL, MariaDB and SQLite: the scheme of the database URL chooses the driver.

```sh
export HECATE_DATABASE_URL=postgresql://crud:secret@localhost:5432/crud   # or mysql://..., mariadb://..., sqlite:///path/to/crud.db
hecate migrate        # creates the relations of migrations/
hecate serve --env development
```

```sh
curl -X POST localhost:8080/authors -H 'content-type: application/json' \
  -d '{"name":"Frank Herbert","books":[{"title":"Dune","isbn":"9780441172719","published":1965}]}'
curl 'localhost:8080/books?limit=20&offset=0'
```

With SQLite, name a file: each connection of the pool would get its own `sqlite://:memory:` database.

In the development environment every SQL statement is logged (`sql.query`), its parameters never.

| Where | What it shows |
|---|---|
| `migrations/` | reversible migrations written with `query.definition`, one text for every dialect |
| `src/crud/entities.lua` | entities and their mapping |
| `src/crud/catalogue.lua` | one unit of work per operation; a transaction around two commits; a unique constraint as a `409` |
| `src/crud/database.lua` | the pool, and the only place that knows which database runs |

## Tests

`hecate test` runs the application against the database of `HECATE_TEST_DATABASE_URL`. The tests **drop and create**
its `authors` and `books` relations: give them a database of their own. Without one they are skipped; with
`HECATE_REQUIRE_DATABASE=1` they fail instead.

In a checkout of the repository: `lua tools/run.lua test examples/crud`.
