---
description: Run the network benchmarks (TCP echo, plaintext HTTP, JSON through the kernel) and the micro-benchmarks of the packages, read their latency and throughput figures, and compare your working tree with a Git reference.
order: 7
---

# Measure performance

*I changed something on a hot path. Did it make hecate slower, and how do I show it?*

Performance is a requirement of hecate, not a bonus. This page shows how to measure it on your machine with the
benchmarks of the repository, how to read the figures, and how to compare your working tree with its base so that a
regression is caught with evidence and not with a feeling. The benchmarks run on Linux and macOS; Windows is a
development platform, not a benchmark target.

## How a benchmark works

A *scenario* is a directory of `benchmarks/scenarios/<name>/` with two Lua files: `server.lua` starts the application
under test and prints `listening <port>`, and `load.lua` drives it and prints one `label value unit` line per measure.
The task `bench` starts the server, runs the load generator for a number of *rounds*, and reports the median and the
spread of each measure.

```mermaid
flowchart TD
    T["lua tools/run.lua<br/>bench SCENARIO"] --> S["server.lua<br/>the application under test"]
    T --> L["load.lua<br/>the load generator"]
    L -- "requests" --> S
    S -- "responses" --> L
    L --> R["measures<br/>per round"]
    R --> M["median, min, max<br/>over the rounds"]
```

The load generator is written in Lua on the reactor of the repository, so no third-party tool is needed. You run
everything from the root of the repository.

## 1. Run the TCP echo scenario

The `tcp-echo` scenario measures the transport layer alone. Its server is an echo server built on `hecate.reactor` and
`hecate.net`. It is the simplest scenario: start here to check that your machine and the task work.

Raise the limit of open files above the number of connections, then run it:

```sh
ulimit -n 20000
lua tools/run.lua bench tcp-echo --rounds=5 --connections=10000 --rate=5000 --duration=10
```

The task prints, for every measure, the median, the minimum and the maximum over the rounds, and the ratio between the
largest and the smallest. This is the output of a short run on a shared virtual machine (100 connections, 1 000
requests per second, 3 rounds). Your figures will differ; look at the shape.

```text
# tcp-echo, 3 rounds
measure                    median          min          max  max/min
throughput                 1000.0        999.0       1000.0     1.00  requests/s
errors                        0.0          0.0          0.0     0.00  connections
latency p50                 644.1        641.1        699.2     1.09  us
latency p90                1179.7       1122.2       1227.3     1.09  us
latency p99                3634.1       3294.7       4705.8     1.43  us
latency p99.9              7762.0       7158.3       8640.7     1.21  us
latency max               10302.3       9271.9      10597.2     1.14  us
```

What to notice: the throughput equals the requested rate and there is no error, so the server kept up. The latency
grows from the median to the tail: the p99.9 is twelve times the p50, which is normal, and it is the tail that a
change usually degrades first. The `max/min` column is the noise of the measure: a column far above 1 means that the
machine was not quiet.

Add `--json` for a machine-readable report.

### The measures

- `throughput` (requests per second) counts the requests completed per second after the warm-up.
- `errors` (connections) counts the connections that failed to open or broke.
- `latency p50`, `p90`, `p99`, `p99.9` and `max` (microseconds) give the latency, measured from the due time.

A throughput below `--rate` means that the server, or the generator, is saturated.

### The options of the load generator

- `--connections` is the number of connections.
- `--rate` is the total number of requests per second.
- `--duration` is the number of seconds measured.
- `--warmup` is the number of seconds before the measure starts.
- `--payload` is the size in bytes of each request.

### Why latency is measured from the due time

The generator is *open loop*. Each connection is due to send one request per interval, whatever the server does. The
latency of a request is measured from the instant it was due, not from the instant it was sent.

A slow server therefore cannot hide its queueing. A generator that waits for a response before sending the next
request would send fewer requests exactly when the server is slow, and the figures would look good: this error is
called coordinated omission.

## 2. Measure the HTTP stack and the kernel

Two scenarios measure HTTP/1.1 with the same kind of open-loop generator. Their connections are
[persistent connections](../../../../user/en/reference/glossary/#http), kept open for several messages.

- `plaintext`: an `http.Server` action answers `GET /plaintext` with `Hello, World!`. It measures the HTTP stack alone.
- `kernel-json`: a `kernel.Application` with one route answers `GET /json` with `{"message":"Hello, World!"}`. The
  result is represented with the declared response schema and encoded as JSON.

The difference between the two is the cost of routing, dispatch and serialisation. If your change is in the router, the
filters, the schemas or the encoding, `kernel-json` is the scenario that sees it.

Both scenarios need the native modules of `json` and `http`. Build them once, then run the scenarios:

```sh
lua tools/run.lua build-native json
lua tools/run.lua build-native http
lua tools/run.lua bench plaintext --rounds=5 --connections=100 --rate=5000 --duration=10
lua tools/run.lua bench kernel-json --rounds=5 --connections=100 --rate=5000 --duration=10
```

Two options are specific to these scenarios:

- `--pipeline=N` writes N requests at once on each connection
  ([pipelining](../../../../user/en/reference/glossary/#http));
- `--path` changes the request target.

The output adds the measure `bad responses`: connections closed because a response was not a `200`.

One server process saturates before the generator does. Raise `--rate` until the throughput stops following it, then
compare commits below that point.

A third scenario, `accept-spread`, measures multi-process serving: connections per second and how evenly the workers
share them, per listening strategy. Its options and its reading are in `benchmarks/README.md`.

### The database scenarios

Three scenarios put `hecate.postgresql`, `sql.Pool` and the ORM behind the kernel, over a table of 10 000 rows that the
server creates:

- `db-single`: `GET /db` reads one row by its key;
- `db-multiple`: `GET /queries?queries=20` reads 20 rows;
- `db-updates`: `GET /updates?queries=20` reads 20 rows, changes them and writes them in one transaction.

They need a PostgreSQL server, named by `HECATE_POSTGRESQL_URL`, and the native modules of `json`, `http` and
`postgresql`. Without them, a scenario reports itself skipped.

```sh
export HECATE_POSTGRESQL_URL='postgresql://postgres:secret@127.0.0.1:5432/postgres?sslmode=disable'
lua tools/run.lua build-native postgresql
lua tools/run.lua bench db-single --rate=500
lua tools/run.lua bench db-updates --server-args=driver --rate=40
```

`--server-args=driver` runs the same statements without the ORM: the difference between the two is the cost of the ORM.
One process saturates on its CPU at a low rate, so choose `--rate` below that point to compare latencies. The measured
figures and their comparison with a Go client are in
[Phase 4 benchmarks](https://github.com/hecate-framework/hecate/blob/main/docs/reviews/phase-4-benchmarks.md).

## 3. Compare with a base

A figure alone says little. `--compare` measures your working tree against a Git reference:

```sh
lua tools/run.lua bench tcp-echo --compare=origin/main --rounds=7
```

The task checks the reference out in `.hecate/bench-base`. It runs the same scenario files against that tree and
against your working tree, alternately (A/B/A/B), on the same host. Alternating spreads the drift of the machine
(temperature, a background job) over both sides instead of loading it on one.

```mermaid
flowchart TD
    B["base<br/>origin/main"] --> A1["round 1: A"]
    H["head<br/>your tree"] --> B1["round 1: B"]
    A1 --> B1
    B1 --> A2["round 2: A"]
    A2 --> B2["round 2: B"]
    B2 --> V["Mann-Whitney U test<br/>and 10 % threshold"]
```

The task exits with status 1 when a difference is both:

- significant (Mann-Whitney U test, p < 0.01);
- **and** larger than 10 % on throughput or p99 latency.

Anything smaller is noise. The base tree uses the native modules built in your working tree: a change to native code
(`json`, `http`) is not compared, so measure it by hand, building each tree in turn.

## 4. Pin the processes

On a machine with several cores, give the server and the generator disjoint cores:

```sh
lua benchmarks/run.lua tcp-echo --server-pin=2 --load-pin=3
```

## 5. Run the micro-benchmarks of a package

Each package keeps its micro-benchmarks in `packages/<package>/benchmarks/<name>.lua`: the JSON codec, the router
match, the schema validators, the scheduler, the logger, the HTTP parser. The same `bench` task lists and runs them:

```sh
lua tools/run.lua bench --list                      # every benchmark and scenario
lua tools/run.lua bench router/match --runs=5       # one benchmark, five rounds
lua tools/run.lua bench json --pin=2,3 --yes        # a whole package, on CPUs 2 and 3
```

A round runs every selected benchmark once, so that the drift of the machine is spread over all of them. The task warns
when the host is not quiet and writes a `summary.md` with the minimum, median, maximum and `max/min` of each measure in
`benchmarks/results/<host>-<date>/`. A benchmark is a Lua file that prints lines of the form `<label> <value> <unit>`.

## 6. Publish figures

Numbers from a shared or virtual machine are good for comparing two commits, not for quoting. For absolute figures,
follow the procedure for a quiet host in
[`benchmarks/README.md`](https://github.com/hecate-framework/hecate/blob/main/benchmarks/README.md): a quiet machine,
a fixed clock speed, pinned processes, at least three runs, and a description of the host.

Pull requests labelled `performance` run the comparison in CI (`benchmarks.yml`).

## Going further

- [Architecture and layers](../explanation/architecture-and-layers.md): what the scenarios cross, from the reactor to the
  kernel, and why each layer can be measured alone.
- [Architecture specifications](../architecture/index.md): the specification of the hot path you changed.
- [The roadmap](../roadmap.md): the benchmarks still to write (validation, routing).
- [`benchmarks/README.md`](https://github.com/hecate-framework/hecate/blob/main/benchmarks/README.md): the full
  procedure for absolute figures, per platform.
