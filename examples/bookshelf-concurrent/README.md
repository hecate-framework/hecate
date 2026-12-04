# shelfwork (concurrent)

The bookshelf's background work, for the part "Concurrency and processes" of the
guide. It is not an HTTP application: it is the code that fetches the
records of books from several services, imports many of them, and checks
ISBNs in other processes.

`src/shelfwork/` holds the code of the pages:

- `sources.lua`: three fake services (`library`, `publisher`, `covers`) and
  one that is down (`archive`), each with a latency. They stand for remote
  services: replace `sources.fetch` with a call of `hecate.http`.
- `records.lua`: `records.fetch(isbn)` asks every source at the same time and
  merges the answers, in a scope.
- `importer.lua`: `importer.run(isbns, workers)` imports many records with a
  few workers and a channel.

`tour/` holds the scripts whose printed results the guides show. Run one from
this directory:

```sh
hecate run tour/waiting.lua        # one after the other, then at the same time
```

Most scripts run on a virtual clock, so their durations are exact. The
repository checks them in CI (`lua tools/run.lua test examples/bookshelf-concurrent`).
