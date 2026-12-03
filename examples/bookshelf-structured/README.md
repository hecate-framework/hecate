# bookshelf (structured)

The bookshelf API after the guides "Build an application with feature
modules" and "Serve and export the contract". It continues
`examples/bookshelf-configured` and reorganises it.

```sh
hecate test
hecate serve --env development      # http://127.0.0.1:8080/openapi.json
hecate run tour/structure.lua       # modules, controllers, services, start order
hecate run tour/contract.lua        # export, serve, lint and diff the contract
hecate contract export --output openapi.json --pretty
hecate contract lint openapi.json
```

| Feature module | What it holds |
|---|---|
| `health` | a route module: `GET /health` |
| `catalogue` | the `Catalogue` service, the books and authors controllers |
| `statistics` | a service and a controller that need the catalogue (`requires`) |

`src/bookshelf/init.lua` is the composition root: it lists the feature
modules and binds the settings as a service. The catalogue lives in memory,
once per process: with several workers each one has its own shelf, so run
one worker (`--workers 1`) until the shelf is in a database.

`tour/` holds the scripts whose printed results the guides show; the
repository checks them in CI
(`lua tools/run.lua test examples/bookshelf-structured`).
