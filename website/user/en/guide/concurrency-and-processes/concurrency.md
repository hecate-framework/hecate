---
description: Fetch a book from several services at once with fork and join, take the first answer with select, pass work through a channel to a few workers, limit what a service sees with a semaphore, and protect shared state with a mutex.
order: 2
---

# Run work at the same time

*How do I do several things at once, wait for them, take the first answer, and share data between them safely?*

The bookshelf shows a book with its title, author, number of pages and cover. Those facts live in three services, so
every book needs three requests. Done one after the other, they take the sum of their times. Done at the same time,
they take the time of the slowest. This page does it, then adds the other tools of the reactor on the same scenario:
taking the first answer, importing many books with a few workers, and keeping a shared counter right.

The code is the project `examples/bookshelf-concurrent`. It is not an HTTP application: it is the background work of
the bookshelf, and its services are fakes with a latency of their own, so that the pages can print exact results. In
your project you replace the fake call with a request of the [HTTP client](../handle-real-traffic/use-the-http-client.md).

> [!NOTE] See more: what "at the same time" means here
> Each computation is a Lua [coroutine](../../reference/glossary.md#concurrency) run by the
> [reactor](../../reference/glossary.md#concurrency) of the process. When one waits for the network it
> *suspends*, and another runs. Nothing runs in parallel on two cores; the waits overlap.
> [The concurrency model](concurrency-model.md) explains coroutines, the reactor and suspension from scratch.

Every primitive below runs inside `reactor.run(fn)`, which runs `fn` in a managed coroutine and returns once `fn` and
everything it started have finished. An action of the HTTP server and every test already run inside one. Outside, a
suspending call raises `NonYieldableContextError`. The scripts use a virtual clock (`reactor.Reactor({ clock =
"virtual" }):run(fn)`): time jumps to the next timer, so the durations they print are exact and the same on every run.
In a program, call `reactor.run`.

```mermaid
flowchart TD
    F["fork / join<br/>do several things, wait for all"] --> S["scope<br/>a group that fails together"]
    S --> SE["select<br/>take the first"]
    SE --> CH["channel + semaphore<br/>pass work, limit it"]
    CH --> M["mutex<br/>protect shared state"]
```

## 1. Fork and join: ask three services at once

The three services are in `src/shelfwork/sources.lua`. Each one has a name, a latency and the books it knows:

<!-- example: examples/bookshelf-concurrent/src/shelfwork/sources.lua -->
```lua
-- Three services that know something about a book, and one that is down.
-- They stand for the remote services a bookshelf asks: each call suspends for
-- the latency of the service, as a real request would, then answers.
local reactor = require("hecate.reactor")

---@class shelfwork.Source
---@field name string
---@field delay number  the latency of the service, in seconds
---@field data table<string, table>  what the service knows, by ISBN
---@field down? boolean  the service refuses connections

local sources = {}

---@type shelfwork.Source
sources.library = {
  name = "library",
  delay = 0.03,
  data = {
    ["9780441172719"] = { title = "Dune", author = "Frank Herbert" },
    ["9780141439587"] = { title = "Emma", author = "Jane Austen" },
  },
}

---@type shelfwork.Source
sources.publisher = {
  name = "publisher",
  delay = 0.01,
  data = {
    ["9780441172719"] = { pages = 412 },
    ["9780141439587"] = { pages = 474 },
  },
}

---@type shelfwork.Source
sources.covers = {
  name = "covers",
  delay = 0.02,
  data = {
    ["9780441172719"] = { cover = "https://covers.example/dune.jpg" },
  },
}

---@type shelfwork.Source
sources.archive = { name = "archive", delay = 0.01, data = {}, down = true }

--- The sources that a record is made from.
---@type shelfwork.Source[]
sources.all = { sources.library, sources.publisher, sources.covers }

--- Asks one source for an ISBN.
---@async
---@param source shelfwork.Source
---@param isbn string
---@return table? entry  what the source knows, nil when it knows nothing
function sources.fetch(source, isbn)
  reactor.sleep(source.delay)
  if source.down then error(source.name .. ": connection refused", 0) end
  return source.data[isbn]
end

return sources
```

`sources.fetch(source, isbn)` sleeps for the latency of the source, as a real request would, then answers with what the
source knows about the ISBN, or `nil`. The library says the title and the author, the publisher the number of
pages, the cover service the address of an image.

`reactor.fork(fn, ...)` starts `fn(...)` as a new [computation](../../reference/glossary.md#concurrency) and returns
a [future](../../reference/glossary.md#concurrency) at once, without waiting. A future is the placeholder of a value
that a computation will produce. `reactor.join(f1, f2, ...)` waits until every future is done and returns their values,
in argument order.

```mermaid
sequenceDiagram
    participant M as records.fetch
    participant L as library
    participant P as publisher
    participant C as covers
    M->>L: fork
    M->>P: fork
    M->>C: fork
    P-->>M: pages (10 ms)
    C-->>M: cover (20 ms)
    L-->>M: title (30 ms)
    Note over M: join: 30 ms in all
```

Here is the function of the bookshelf that does it, `src/shelfwork/records.lua`:

<!-- example: examples/bookshelf-concurrent/src/shelfwork/records.lua -->
```lua
-- The record of a book: what every source knows, merged.
local reactor = require("hecate.reactor")
local sources = require("shelfwork.sources")

---@class shelfwork.Record
---@field isbn string
---@field title? string
---@field author? string
---@field pages? integer
---@field cover? string

local records = {}

--- Asks every source about an ISBN at the same time and merges the answers.
--- The calls overlap, so the record takes as long as the slowest source, not
--- the sum of them. If a source fails, the others are cancelled and the
--- failure is raised.
---@async
---@param isbn string
---@param list? shelfwork.Source[]  the sources to ask, `sources.all` by default
---@return shelfwork.Record
function records.fetch(isbn, list)
  return reactor.scope(function(scope)
    local futures = {}
    for index, source in ipairs(list or sources.all) do
      futures[index] = scope:fork(sources.fetch, source, isbn)
    end
    local record = { isbn = isbn }
    for _, future in ipairs(futures) do
      for key, value in pairs(future:value() or {}) do record[key] = value end
    end
    return record
  end)
end

return records
```

`records.fetch` forks one computation per source, then waits for each future with `future:value()` and merges what
they know into one record. All three are started before the first is awaited, which is what makes them overlap. Now
the script `tour/fork_join.lua`. Run it from the project directory with `hecate run tour/fork_join.lua`.

<!-- example: examples/bookshelf-concurrent/tour/fork_join.lua -->
```lua
-- Fetch the record of a book from three sources at once. Run it from the
-- project directory: `hecate run tour/fork_join.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local records = require("shelfwork.records")
local sources = require("shelfwork.sources")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local isbn = "9780441172719"

  -- By hand: `fork` starts a computation and returns a future at once;
  -- `join` waits for the futures and returns their values in argument order.
  local library, publisher = reactor.join(
    reactor.fork(sources.fetch, sources.library, isbn),
    reactor.fork(sources.fetch, sources.publisher, isbn))
  print(library.title, publisher.pages)
  -- Prints: Dune	412

  -- The same with every source, merged into one record.
  local started = reactor.now()
  local record = records.fetch(isbn)
  print(pretty(record))
  -- Prints: {
  --   "author": "Frank Herbert",
  --   "cover": "https://covers.example/dune.jpg",
  --   "isbn": "9780441172719",
  --   "pages": 412,
  --   "title": "Dune"
  -- }
  print(("%.2f s"):format(reactor.now() - started))
  -- Prints: 0.03 s

  -- A book that no source knows is a record with only its ISBN.
  print(pretty(records.fetch("9780140449136")))
  -- Prints: {
  --   "isbn": "9780140449136"
  -- }

  -- One source is down: the others are cancelled, and the failure is raised
  -- by the scope, after the time of the first failure, not of the slowest.
  started = reactor.now()
  local ok, err = pcall(records.fetch, isbn, { sources.library, sources.archive, sources.covers })
  print(ok, err, ("%.2f s"):format(reactor.now() - started))
  -- Prints: false	archive: connection refused	0.01 s
end)
```

Read the prints in order:

- The first is the plain use: two forks, one `join`. The values come back in the order of the arguments, not in the
  order the answers arrived (the publisher answered first). That is why `library.title` is the title.
- The record is the merge of three answers: the author and the title from the library, the pages from the publisher,
  the cover from the cover service. And it took 0.03 s, the latency of the slowest source, where one after the other
  it would take 0.06 s.
- A book that no source knows gives a record with only its ISBN. A missing answer is `nil`, not an error.
- The last case is the interesting one. The `archive` source is down: it raises an error after 0.01 s. The scope that
  `records.fetch` opened cancelled the other two lookups and raised that error, after 0.01 s and not after 0.03 s. The
  caller gets one error, and nothing is left running behind it.

## 2. Scopes: a group that succeeds or fails together

The last behaviour comes from `reactor.scope(fn)`, which `records.fetch` uses. A scope owns the computations forked in
it and has four rules. It does not end before they all have ended. When one fails, it cancels the others and raises
the first failure. Cancelling a scope cancels everything inside it. And work that must outlive it is started with
`reactor.detach`.

Use a scope whenever you want to handle the failure of a group, as `records.fetch` does. A computation forked directly
in the scope of the caller, outside any scope of yours, fails the caller's scope when it fails, even if you catch the
error of `join`.

A future also has `value()` (waits for its result, or raises the failure), `cancel()`, `done()` and `state()`, which
is one of `pending`, `completed`, `failed` and `cancelled`.

> [!NOTE] See more: structured concurrency
> The four rules are called structured concurrency: a computation never outlives the block of code that started it.
> [The concurrency model](concurrency-model.md#5-scopes-concurrency-with-a-shape) explains why, and
> [Deadlines and cancellation](deadlines-and-cancellation.md) shows what a cancelled computation leaves behind.

## 3. Select: take the first answer

Sometimes you want only one answer. The cover of a book is on two mirrors, a far one and a near one, and the first to
answer wins. `reactor.select(...)` waits for the first of several alternatives, returns its position and its value, and
cancels the futures that lost. An alternative is a future or a channel operation.

<!-- example: examples/bookshelf-concurrent/tour/select.lua -->
```lua
-- Take the first answer, and stop a loop on a signal. Run it from the project
-- directory: `hecate run tour/select.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  --- Asks one mirror of the cover service.
  local function mirror(name, delay)
    return reactor.fork(function()
      reactor.sleep(delay)
      return "cover from " .. name
    end)
  end

  -- The first mirror to answer wins; the other one is cancelled.
  local far, near = mirror("eu", 0.05), mirror("us", 0.02)
  local index, cover = reactor.select(far, near)
  print(index, cover)
  -- Prints: 2	cover from us

  -- The loser is told to stop; it stops at its next turn, not at once.
  reactor.sleep(0)
  print(far:state(), near:state())
  -- Prints: cancelled	completed

  -- A channel operation is an alternative too. This loop handles ISBNs until
  -- a stop request arrives.
  local jobs, stop = reactor.Channel(0), reactor.Channel(0)
  reactor.fork(function()
    jobs:send("9780441172719")
    jobs:send("9780141439587")
    reactor.sleep(0.01)
    stop:send("stop")
  end)
  local handled = {}
  while true do
    local which, value = reactor.select(jobs:receive_op(), stop:receive_op())
    if which == 2 then break end
    handled[#handled + 1] = value
  end
  print(table.concat(handled, ", "))
  -- Prints: 9780441172719, 9780141439587
end)
```

The first print says that the second alternative won, with its value. The futures show what happened to the loser:
`cancelled`. (The loser stops at its next turn, not on the instant, which is why the script gives it one with
`reactor.sleep(0)` before it looks.)

The second part uses a channel operation as an alternative: a loop that handles ISBNs until a stop request arrives.
`jobs:receive_op()` and `stop:receive_op()` are alternatives that `select` waits for together. The loop handled both
ISBNs, then the stop request ended it. A channel operation takes effect only when it is the one selected, so a
losing `receive_op()` takes no value and a losing `send_op(v)` sends nothing.

When several alternatives are ready at once, the first in argument order wins. The order is a priority, not a
random choice. To bound the time of a call, the tool is not `select` but `reactor.deadline`, on the next page.

## 4. Channels: pass work to a few workers

Forking one computation per ISBN is right for three services, and wrong for ten thousand books: you would ask the
services ten thousand questions at once. The usual shape is a few workers that take jobs from a queue.

A [channel](../../reference/glossary.md#concurrency) carries values between coroutines. `reactor.Channel(capacity)`
holds up to `capacity` values. `send` suspends while the channel is full, so a fast producer waits for slow workers:
that is [back-pressure](../../reference/glossary.md#concurrency). `receive` suspends while it is empty. With capacity 0,
each `send` waits for a `receive`. `close()` ends the channel: receivers first take what is still buffered, then
`receive` raises `ClosedChannelError`, and so does a `send` on a closed channel.

This is `src/shelfwork/importer.lua`:

<!-- example: examples/bookshelf-concurrent/src/shelfwork/importer.lua -->
```lua
-- The importer: fetches the records of many ISBNs with a few workers.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local records = require("shelfwork.records")

local importer = {}

--- Fetches the record of each ISBN, `workers` at a time. A producer sends the
--- ISBNs through a channel with room for two, so it waits when the workers
--- are busy; each worker takes the next ISBN when it is free.
---@async
---@param isbns string[]
---@param workers integer
---@param on_done? fun(record: shelfwork.Record)  called as each record is ready
---@return shelfwork.Record[] records  in the order of `isbns`
function importer.run(isbns, workers, on_done)
  local jobs = reactor.Channel(2)
  local result = {}
  reactor.scope(function(scope)
    scope:fork(function()
      for index, isbn in ipairs(isbns) do jobs:send({ index = index, isbn = isbn }) end
      jobs:close()
    end)
    for _ = 1, workers do
      scope:fork(function()
        while true do
          local ok, job = pcall(jobs.receive, jobs)
          if not ok then
            -- Closed and drained: the work is over. Anything else is a failure.
            if core.is_instance_of(job, core.ClosedChannelError) then return end
            error(job, 0)
          end
          result[job.index] = records.fetch(job.isbn)
          if on_done then on_done(result[job.index]) end
        end
      end)
    end
  end)
  return result
end

return importer
```

One computation sends the ISBNs and closes the channel. `workers` computations loop: take a job, fetch the record,
store it at the position of the job. When the channel is closed and empty, `receive` raises `ClosedChannelError`, and
the worker ends. Any other error is a real failure and is raised again, so that the scope handles it. The scope ends
when everyone has ended, and `importer.run` returns the records in the order of the ISBNs, whatever the order the
workers finished in.

<!-- example: examples/bookshelf-concurrent/tour/importer.lua -->
```lua
-- Import many records with a few workers, and limit what a service sees. Run
-- it from the project directory: `hecate run tour/importer.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local importer = require("shelfwork.importer")
local sources = require("shelfwork.sources")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local isbns = { "9780441172719", "9780141439587", "9780141439518", "9780140449136" }

  -- Four records, two workers at a time: two rounds of 0.03 s.
  local started = reactor.now()
  local finished = {}
  local imported = importer.run(isbns, 2, function(record)
    finished[#finished + 1] = record.isbn
  end)
  print(("%.2f s"):format(reactor.now() - started))
  -- Prints: 0.06 s
  print(table.concat(finished, ", "))
  -- Prints: 9780441172719, 9780141439587, 9780141439518, 9780140449136
  for index, record in ipairs(imported) do
    print(index, record.isbn, record.title or "(unknown)")
  end
  -- Prints: 1	9780441172719	Dune
  -- 2	9780141439587	Emma
  -- 3	9780141439518	(unknown)
  -- 4	9780140449136	(unknown)

  -- A semaphore bounds how many computations are inside a section at once:
  -- the library accepts two requests at a time, and five are made.
  local permits = reactor.Semaphore(2)
  local inside, peak = 0, 0
  started = reactor.now()
  local futures = {}
  for n = 1, 5 do
    futures[n] = reactor.fork(function()
      local permit <close> = permits:acquire()
      inside = inside + 1
      peak = math.max(peak, inside)
      sources.fetch(sources.library, isbns[1])
      inside = inside - 1
    end)
  end
  reactor.join(table.unpack(futures))
  print(("at most %d at once, %.2f s"):format(peak, reactor.now() - started))
  -- Prints: at most 2 at once, 0.09 s
end)
```

Four books with two workers take two rounds of 0.03 s: 0.06 s, against 0.12 s one by one and 0.03 s with all four at
once. The workers finished the ISBNs in this order, and the records come back in the order of the list, with the
title where a source knew the book. You choose the number of workers: it is how many questions your services see at
once.

The second part of the script is the other way to limit that number. A
[semaphore](../../reference/glossary.md#concurrency) counts units. `reactor.Semaphore(2)` has two;
`permits:acquire()` waits for one and returns a permit, and `local permit <close> = ...` gives it back when the
block ends, by return or by error. Five lookups went through a semaphore of two: never more than two at once, and
three rounds of 0.03 s, so 0.09 s. Use a channel when work flows through a fixed team, and a semaphore when any
computation may do the work but only a few at a time may be inside one section.

## 5. A mutex: protect shared state

The reactor runs one computation at a time, so the code between two suspension points is never interleaved with
other code. A sequence that suspends in the middle is not safe: another computation can run there and change the same
state. Here are two members who borrow the last copy of a book.

<!-- example: examples/bookshelf-concurrent/tour/lending.lua -->
```lua
-- Two members borrow the last copy of a book. Run it from the project
-- directory: `hecate run tour/lending.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local copies = 1
  local lent = {}

  -- Check the stock, check the member's card with another service, then take
  -- the copy. The second step suspends, and another member can run there.
  local function lend(member)
    if copies > 0 then
      reactor.sleep(0.01) -- a suspension point
      copies = copies - 1
      lent[#lent + 1] = member
    end
  end

  reactor.join(reactor.fork(lend, "ada"), reactor.fork(lend, "grace"))
  print(copies, table.concat(lent, ", "))
  -- Prints: -1	ada, grace

  -- The same, with the whole sequence under a mutex: one member at a time.
  copies, lent = 1, {}
  local mutex = reactor.Mutex()
  local function lend_exclusively(member)
    local permit <close> = mutex:lock() -- released when the function ends
    lend(member)
  end

  reactor.join(reactor.fork(lend_exclusively, "ada"), reactor.fork(lend_exclusively, "grace"))
  print(copies, table.concat(lent, ", "))
  -- Prints: 0	ada
end)
```

The first print is wrong, and it is the whole lesson. Both members saw `copies > 0`, both waited for their card to
be checked (a suspension point), and both took a copy: the stock is -1 and two members hold the one copy. Nobody
raised an error. The second print uses a [mutex](../../reference/glossary.md#concurrency). `mutex:lock()` waits until
the mutex is free and returns a permit, and a `<close>` variable releases it when the function ends, by return or by
error. The check and the update are now one exclusive sequence: Ada gets the copy, Grace finds none. Waiters get the
mutex in arrival order.

Prefer designs that need no lock:

- keep state local to a request, or in a scoped service of the container
  ([Use the container](../handle-real-traffic/use-the-container.md));
- give the state to one computation and send it messages through a channel;
- do not suspend inside a read-modify-write sequence.

State in a process is not shared with the other [workers](../../reference/glossary.md#concurrency) of a multi-process
server: what several processes must agree on, such as the stock of a book, belongs in a database.

For waiting until a condition is true, `reactor.Monitor()` gives a [monitor](../../reference/glossary.md#concurrency)
and its conditions. A woken waiter must test its condition again in a `while` loop, because another computation may
have changed it first.

## 6. Traps

- **A detached computation outlives its scope.** `reactor.detach(fn)` starts `fn` in the application scope. Its failure
  is seen only through its future, or through the `on_unobserved_failure` option of the reactor when nothing waits for
  it. Use it for work that must survive the request, and only then.
- **A long calculation holds the thread.** Concurrency overlaps waits. A loop that calculates for a second stops every
  other computation. See [Offload CPU-bound work](offload-cpu-bound-work.md).
- **Some calls cannot suspend.** The comparison function of `table.sort`, the replacement function of `string.gsub`,
  some metamethods and a module being loaded by `require` cannot. A suspending call there raises
  `NonYieldableContextError`.
- **Cleanup in a cancelled scope cannot suspend**, unless it runs in `reactor.shield`. See
  [Run cleanup while a scope is cancelled](deadlines-and-cancellation.md#3-run-cleanup-while-a-scope-is-cancelled).

## Going further

- [Deadlines and cancellation](deadlines-and-cancellation.md): the lookup is too slow. Bound it, and know what each
  cancelled operation leaves behind.
- [Offload CPU-bound work](offload-cpu-bound-work.md): the slow part is calculation, not waiting.
- [Run processes and pass connections](run-processes-and-pass-connections.md): use several cores with several processes.
- [The concurrency model](concurrency-model.md): the picture behind these primitives, if you came here first.
- Reference: [`hecate.reactor`](../../reference/reactor/index.md).
