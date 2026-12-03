# bookshelf (configured)

The bookshelf API after the guides "Configure an application" and "Log
structured records". It continues `examples/bookshelf-validated`.

```sh
hecate test
hecate serve --env development      # http://127.0.0.1:8080
hecate run tour/layers.lua          # where each setting comes from
hecate run tour/behaviour.lua       # the same code, configured two ways
hecate run tour/logging.lua         # what the log looks like
```

What is new:

- `src/bookshelf/settings.lua` declares the keys of the application (`shelf`
  and `database`, with a secret password) and loads the configuration.
- `config/` has one file per environment: `default.lua`, `development.lua`,
  `test.lua`, `production.lua`. The production file has no password: it comes
  from `HECATE_DATABASE__PASSWORD` or from a secret file.
- `src/bookshelf/request_context.lua` is a filter that tags every record of a
  request with its `request_id` (`log.bind`).
- The domain logs "book added" through `hecate.log`.

Run it in production mode with a password from the environment:

```sh
HECATE_DATABASE__PASSWORD=change-me hecate serve
```

`tour/` holds the scripts whose printed results the guides show; the
repository checks them in CI
(`lua tools/run.lua test examples/bookshelf-configured`).
