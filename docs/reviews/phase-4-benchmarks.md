# Phase 4 benchmarks: database scenarios

Roadmap item "Benchmarks: database scenarios", and the performance condition of
[ADR 0014](../adr/0014-wire-protocol-drivers-in-lua.md) (the drivers of PostgreSQL, MySQL and MariaDB now bind Rust
libraries, [ADR 0037](../adr/0037-database-drivers-bind-rust-libraries.md); the comparison is still asked for). What to
do about the results is [OQ-202](../open-questions.md), the owner's decision.

## Summary

- One Hecate process on one core serves 6 to 14 times fewer requests per second than a Go server (`net/http` and `pgx`)
  that runs the same statements. Below saturation, the median latency is 1.6 to 2.0 times higher.
- The limit is the CPU of the process. The ORM roughly doubles it when a request reads or writes 20 rows.
- `sql.Pool` resets the session on every release: about 320 µs of CPU and two round trips, against about 140 µs for one
  point query. `pgx` does no reset.
- These scenarios cover PostgreSQL only. MySQL and MariaDB have their driver benchmark (`mysql/bulk`) but no scenario.

## Method

- Scenarios `db-single` (`GET /db`, one row), `db-multiple` (`GET /queries?queries=20`) and `db-updates`
  (`GET /updates?queries=20`: 20 rows read by key, changed, written in one transaction), over a table of 10 000 rows.
  Server: `benchmarks/lib/db_server.lua`; load: `benchmarks/lib/http_load.lua`.
- Candidates: `orm` (`hecate.orm` over `sql.Pool`), `driver` (the same statements on a pooled connection), `pgx` (the
  appendix). Pool of 16 connections; TLS off (`sslmode=disable`, see OQ-201).
- Host: a 4-vCPU cloud virtual machine (Intel Xeon 2.10 GHz), Lua 5.5.1, PostgreSQL 16 on the same machine, Go 1.27.5,
  `pgx` 5.14.1. Server pinned to one core (`GOMAXPROCS=1` for Go), load generator to another.
- 5 rounds, the candidates alternating; 64 connections. Capacity: an arrival rate above what the server can serve.
  Latency: a rate below it (500, 60 and 40 requests per second), warm-up 1 s, 5 s measured.
- Figures of a shared virtual machine are **indicative**: read the ratios. The published absolute figures come from
  dedicated hardware ([benchmarks/README.md](../../benchmarks/README.md)).

## Results

Medians of 5 rounds; minimum and maximum in parentheses.

| Capacity, requests/s | `db-single` | `db-multiple` | `db-updates` |
|---|---|---|---|
| `orm` | 1 009 (908-1 144) | 152 (135-173) | 74 (72-87) |
| `driver` | 1 233 (1 045-1 335) | 289 (249-292) | 156 (149-172) |
| `pgx` | 17 683 (17 448-19 752) | 1 688 (1 597-1 969) | 1 379 (1 195-1 603) |

The `db-single` figure of `pgx` is a floor: its server used 39 µs of CPU per request, so the Lua load generator, not the
server, was probably the limit.

| Server CPU per request, µs | `db-single` | `db-multiple` | `db-updates` |
|---|---|---|---|
| `orm` | 982 | 6 606 | 13 431 |
| `driver` | 800 | 3 431 | 6 204 |
| `pgx` | 39 | 419 | 700 |

| Latency below saturation, p50 / p99, ms | `db-single` | `db-multiple` | `db-updates` |
|---|---|---|---|
| `orm` | 2.5 / 18.5 | 10.3 / 16.1 | 18.9 / 26.2 |
| `driver` | 2.3 / 20.1 | 6.6 / 11.4 | 10.7 / 17.5 |
| `pgx` | 1.4 / 4.5 | 3.3 / 6.9 | 5.6 / 11.5 |

No candidate had an error. The p99 of `db-single` varies widely between rounds for the two Hecate candidates (6 to
27 ms); the cause was not looked for.

## Where the time goes

Measured in one process, one connection, a point query of two attributes (CPU time per operation):

| Operation | CPU, µs |
|---|---|
| `connection:query(text, parameters)` | 110 to 140 |
| `connection:query(expression tree)` | 180 |
| `pool:with` around nothing (acquire and `reset`) | 320 |
| `Connection:reset()` alone | 200 |
| `repository:find`, per row of 20 | 207 |
| `repository:find` and `commit` of an update, per row of 20 | 486 |

Sending `ROLLBACK` and the reset statements as one batch gave 240 µs for `pool:with` around nothing and 387 µs (from
466) around one query; wall time fell from 671 to 542 µs. Tried locally; not part of this change (OQ-202).

## P5: the class-bound build of `schema`

[Phase 2 benchmarks](phase-2-benchmarks.md) kept P5 to be judged on these scenarios. A two-integer object: plain build
1.45 µs, class-bound build 2.7 µs, so about 1.2 µs more per instance. The ORM creates its entities with
`core.allocate`, not with a `schema` build, so the database read path does not pay it. An action that did build 20
instances would add about 24 µs to a request that costs several milliseconds (under 1 %). **Kept.**

## Appendix: the reference client

It is not committed as a program: it would bring a Go module into the repository, and a new third-party dependency needs
an ADR. To run it, save it as `spikes/bench-db/go/main.go`, run `go mod init dbref`, `go get
github.com/jackc/pgx/v5@v5.14.1`, `go build`, start it with `GOMAXPROCS=1` and give its port to the `load.lua` of a
scenario.

```go
// Reference server of the database scenarios: net/http and pgx, the same statements on the same table.
package main

import (
	"context"
	"encoding/json"
	"fmt"
	"math/rand/v2"
	"net"
	"net/http"
	"os"
	"slices"
	"strconv"

	"github.com/jackc/pgx/v5/pgxpool"
)

type world struct {
	ID           int32 `json:"id"`
	RandomNumber int32 `json:"randomnumber"`
}

const selectRow = "SELECT id, randomnumber FROM hecate_bench_world WHERE id = $1"
const updateRow = "UPDATE hecate_bench_world SET randomnumber = $1 WHERE id = $2"

func random() int32 { return int32(rand.IntN(10000) + 1) }

func main() {
	config, err := pgxpool.ParseConfig(os.Getenv("HECATE_POSTGRESQL_URL"))
	if err != nil {
		panic(err)
	}
	config.MaxConns = 16
	pool, err := pgxpool.NewWithConfig(context.Background(), config)
	if err != nil {
		panic(err)
	}
	read := func(ctx context.Context, count int, change bool) ([]world, error) {
		ids := make([]int32, count)
		for i := range ids {
			ids[i] = random()
		}
		slices.Sort(ids)
		connection, err := pool.Acquire(ctx)
		if err != nil {
			return nil, err
		}
		defer connection.Release()
		worlds := make([]world, count)
		for i, id := range ids {
			if err := connection.QueryRow(ctx, selectRow, id).Scan(&worlds[i].ID, &worlds[i].RandomNumber); err != nil {
				return nil, err
			}
		}
		if change {
			tx, err := connection.Begin(ctx)
			if err != nil {
				return nil, err
			}
			defer tx.Rollback(ctx)
			for i := range worlds {
				worlds[i].RandomNumber = random()
				if _, err := tx.Exec(ctx, updateRow, worlds[i].RandomNumber, worlds[i].ID); err != nil {
					return nil, err
				}
			}
			if err := tx.Commit(ctx); err != nil {
				return nil, err
			}
		}
		return worlds, nil
	}
	handle := func(change, single bool) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			count := 1
			if !single {
				count, _ = strconv.Atoi(r.URL.Query().Get("queries"))
				count = min(max(count, 1), 500)
			}
			worlds, err := read(r.Context(), count, change)
			if err != nil {
				http.Error(w, err.Error(), 500)
				return
			}
			var body []byte
			if single {
				body, _ = json.Marshal(worlds[0])
			} else {
				body, _ = json.Marshal(worlds)
			}
			w.Header().Set("Content-Type", "application/json")
			w.Header().Set("Content-Length", strconv.Itoa(len(body)))
			w.Write(body)
		}
	}
	http.HandleFunc("/db", handle(false, true))
	http.HandleFunc("/queries", handle(false, false))
	http.HandleFunc("/updates", handle(true, false))
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		panic(err)
	}
	fmt.Println("listening", listener.Addr().(*net.TCPAddr).Port)
	panic(http.Serve(listener, nil))
}
```
