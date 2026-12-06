# bookshelf (shipped)

The bookshelf API after the guides of the part "Ship it": the bookshelf of
"Validate input with schemas", with its limits, its TLS files and its worker
processes set by the configuration. It continues `examples/bookshelf-validated`.

```sh
hecate test
hecate serve --env development      # http://127.0.0.1:8080, one process
hecate serve --workers 4            # production, four workers
hecate run tour/limits.lua          # what the limits of the server do
hecate run tour/tls.lua             # the application over HTTPS
```

`src/bookshelf/serving.lua` declares the `http` section of the configuration
(`host`, `port`, `max_content`, `max_connections`, `head_timeout`,
`idle_timeout`, `tls.certificate_file`, `tls.key_file`) and turns it into the
options of `hecate.http.Server`. `config/production.lua` sets the workers, the
grace period and a bound on the connections. A variable of the environment
sets any key: `HECATE_HTTP__PORT=9000`, `HECATE_HTTP__HOST=0.0.0.0`.

`tour/tls.lua` uses the throwaway keys of `packages/net/tests/fixtures`, and
needs the native TLS module (`lua tools/run.lua build-native net`). The
repository checks the tour in CI
(`lua tools/run.lua test examples/bookshelf-shipped`).
