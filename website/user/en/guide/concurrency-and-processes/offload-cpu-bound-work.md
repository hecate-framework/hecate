---
description: Keep the reactor serving other clients while a long calculation runs - fingerprint a catalogue on the libuv thread pool with reactor.offload, write a self-contained function, know which values cross and which do not, handle its errors, and size the pool.
order: 4
---

# Offload CPU-bound work

*Part of my code calculates for a long time. How do I keep it from freezing every other client?*

Suspension shares the processor while a computation *waits*. A computation that *calculates* does not wait: it
holds the thread until it is done. The bookshelf has such work: fingerprinting every book of a catalogue, hashing a
password, compressing an export, parsing a large document. While one of them runs, no other request of the process
makes progress. This page shows how to move that work to another thread with `reactor.offload`, and what the move
costs: the function must travel alone, and what it receives and returns is copied.

The code is the project `examples/bookshelf-concurrent`. Its scripts here run on the real clock, because the thread
pool does.

> [!NOTE] See more: why one thread
> A hecate process runs one [reactor](../../reference/glossary.md#concurrency) on one thread. Computations take turns,
> and a turn ends only when the computation [suspends](../../reference/glossary.md#concurrency). So a calculation that
> never waits never ends its turn. [The concurrency model](concurrency-model.md#4-suspension-points) explains turns and
> suspension points.

```mermaid
sequenceDiagram
    participant R as Reactor thread
    participant P as Pool thread
    Note over R: other clients are served
    R->>P: offload(fingerprint_all, books)
    Note over R: the caller is suspended,<br/>the reactor goes on
    Note over P: the calculation runs
    P-->>R: the result, copied
    Note over R: the caller resumes
```

## 1. Move a calculation to the thread pool

`reactor.offload(fn, ...)` runs `fn(...)` on a thread of the thread pool of libuv, and returns its results. It suspends
the caller, like any waiting call, so the reactor keeps running the other computations. Call it inside
`reactor.run`.

`tour/offload.lua` fingerprints two books: the FNV-1a hash of their text, mixed 100,000 times to make the work
heavy. It first runs the work on the reactor thread, then on the pool, with a ticker that counts the turns the
reactor gives it. Run it from the project directory with `hecate run tour/offload.lua`.

<!-- example: examples/bookshelf-concurrent/tour/offload.lua -->
```lua
-- Fingerprint the books of a catalogue: CPU-bound work, on the reactor thread
-- and then on the thread pool. Run it from the project directory:
-- `hecate run tour/offload.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

--- A fingerprint of each book: the FNV-1a hash of its text, mixed `rounds`
--- times to make the work worth a thread. It captures nothing from the
--- surrounding code, so it can run in another Lua state: everything it needs
--- is an argument.
---@param books { isbn: string, title: string }[]
---@param rounds integer
---@return table<string, string> fingerprints  by ISBN
local function fingerprint_all(books, rounds)
  local result = {}
  for _, book in ipairs(books) do
    local text = book.isbn .. "|" .. book.title
    local hash = 0xcbf29ce484222325
    for _ = 1, rounds do
      for index = 1, #text do
        hash = (hash ~ text:byte(index)) * 0x100000001b3
      end
    end
    result[book.isbn] = ("%016x"):format(hash)
  end
  return result
end

local books = {
  { isbn = "9780441172719", title = "Dune" },
  { isbn = "9780141439587", title = "Emma" },
}
local ROUNDS = 100000

reactor.run(function()
  -- A ticker that counts the turns the reactor gives it. It runs whenever
  -- the main computation waits.
  local ticks = 0
  local ticker = reactor.fork(function()
    while true do
      reactor.sleep(0.001)
      ticks = ticks + 1
    end
  end)
  reactor.sleep(0.01)

  -- On the reactor thread: nothing else runs until the function returns.
  ticks = 0
  local inline = fingerprint_all(books, ROUNDS)
  print(("on the reactor: the ticker ran %d times meanwhile"):format(ticks))
  -- Prints: on the reactor: the ticker ran 0 times meanwhile

  -- On the thread pool: the caller waits, the reactor goes on.
  ticks = 0
  local offloaded = reactor.offload(fingerprint_all, books, ROUNDS)
  print(("on the pool: the ticker ran meanwhile: %s"):format(ticks > 0 and "yes" or "no"))
  -- Prints: on the pool: the ticker ran meanwhile: yes
  ticker:cancel()

  -- The same result: the table of results was copied back.
  print(pretty(offloaded))
  -- Prints: {
  --   "9780141439587": "e69d4db3c4909625",
  --   "9780441172719": "8bb20854a8aa05a5"
  -- }
  print(offloaded["9780441172719"] == inline["9780441172719"])
  -- Prints: true
end)
```

Read the prints in order:

- On the reactor thread, **the ticker ran 0 times**. For as long as the calculation lasted, nothing else ran. In a
  server, that is every client frozen.
- On the pool, **the ticker ran meanwhile**: the reactor was free. The caller was suspended on `offload`, as it would
  be on a socket read.
- The result is a table of fingerprints, copied back from the other thread, and it equals what the reactor thread
  computed: the work is the same, only its place changed.

## 2. Write a self-contained function

The function runs in a separate Lua state, with a fresh environment for each call. It sees the standard libraries and
`require`. It sees nothing of your program: no global of yours, no module you loaded, no reactor.

The function travels to the pool as bytecode. The local variables it captures from the code around it (its
*upvalues*) do not travel with it. So `offload` refuses a function that captures anything except the global
environment, and raises an `ArgumentError` that names the variable. What the function needs arrives as an argument.
That is why `fingerprint_all` in the script takes `books` and `rounds`, and defines its helpers inside.

To use a module on the pool, `require` it inside the function. The pool thread searches the paths of the `LUA_PATH`
and `LUA_CPATH` environment variables, not a `package.path` that your program changed while running.

Three rules follow:

- the function must not call anything that suspends;
- a global it assigns disappears with the call;
- it must not change the standard library tables, which every later call on that thread shares.

## 3. Know what crosses and what does not

Arguments and results are **copied** from one Lua state to the other. The values that can cross are:

- `nil`, booleans and strings, of any length and with any bytes;
- numbers: an integer stays an integer, a float stays a float;
- plain tables of these: no metatable, keys that are booleans, numbers or strings, no cycle, at most 100 levels of
  nesting.

A table reached twice is copied twice. There is no limit on the number of arguments or results, and `nil` keeps its
place. A function, a coroutine, a userdata, or a table with a metatable (an instance of a class) cannot cross.

`tour/offload_rules.lua` shows each rule, and what the caller sees when it is broken.

<!-- example: examples/bookshelf-concurrent/tour/offload_rules.lua -->
```lua
-- What an offloaded function may capture, receive and return, and how its
-- failures arrive. Run it from the project directory:
-- `hecate run tour/offload_rules.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

reactor.run(function()
  -- A function that uses a local of the code around it cannot travel: the
  -- pool thread has no such variable. It is refused before anything runs.
  local rounds = 3
  local ok, err = pcall(reactor.offload, function() return rounds end)
  print(ok, core.name(err))
  -- Prints: false	ArgumentError
  print(err.message:match("captures the local variable %w+"))
  -- Prints: captures the local variable rounds

  -- Pass it as an argument.
  print(reactor.offload(function(n) return n * 2 end, rounds))
  -- Prints: 6

  -- Plain tables are copied, in and out: the pool never sees your table.
  local shelf = { { title = "Dune", pages = 412 }, { title = "Emma", pages = 474 } }
  local total = reactor.offload(function(list)
    local sum = 0
    for _, book in ipairs(list) do sum = sum + book.pages end
    list[1].title = "changed on the pool"
    return sum
  end, shelf)
  print(total, shelf[1].title)
  -- Prints: 886	Dune

  -- An instance of a class has a metatable: it does not cross.
  local Book = core.class("Book")
  core.finalise(Book)
  ok, err = pcall(reactor.offload, function(book) return book end, Book())
  print(ok, core.name(err))
  -- Prints: false	ArgumentError

  -- An error of the function reaches the caller as an `OffloadError`.
  ok, err = pcall(reactor.offload, function() error("corrupt catalogue", 0) end)
  print(core.name(err), err.context.reason, err.message)
  -- Prints: OffloadError	raised	reactor.offload: corrupt catalogue
end)
```

Read it in order:

1. A function that uses `rounds`, a local of the code around it, is refused before anything runs. The message names
   the variable. The fix is the argument: `reactor.offload(function(n) return n * 2 end, rounds)`.
2. The function changed `list[1].title` and returned a sum. The caller's `shelf[1].title` is still `"Dune"`:
   the pool worked on a copy, so it cannot modify your data and you cannot share data with it. What you want back,
   you return.
3. An instance of a class does not cross, as an argument or as a result. Turn it into a plain table of what the
   function needs (a schema's `represent` does that for the instances of a class-bound schema) and rebuild the
   instance on the way back.
4. An error in the function reaches the caller as `reactor.OffloadError`, whose `context.reason` is `"raised"`. The
   message is `reactor.offload:` followed by the original message. The context also has `traceback`, the traceback on
   the pool thread, and `code`, the code of a hecate error. The original error object stays on the pool.

Two other reasons exist: `"result"` (a result cannot be copied) and `"pool_thread"` (the pool thread itself failed:
the function cannot be loaded there, or the arguments cannot be decoded).

## 4. Bound the work, not only the wait

A function that waits in the queue (section 5) is never started if its caller is cancelled, by `reactor.deadline` or by
its scope. A function that already runs cannot be interrupted:

- its caller is released at once, and the late result is discarded;
- the pool thread stays busy until the function returns;
- `reactor.run` does not return before the function does.

So a deadline protects the caller, not the pool. Give long work its own limit: a maximum input size, or a number of
rounds. See [Deadlines and cancellation](deadlines-and-cancellation.md).

## 5. Size the pool

The pool has 4 threads by default. It is shared with the file system and with name resolution. So that offloaded work
never takes every thread, at most 3 functions run on the pool at once: the pool size minus one. Further calls wait in
a queue and start in arrival order. Change the limit with the `max_offloads` option of the reactor:

```lua
reactor.Reactor({ max_offloads = 2 }):run(main)
```

The size of the pool is fixed when it is first used, and its threads never exit. A program that offloads a lot sets the
environment variable `UV_THREADPOOL_SIZE` (from 1 to 1024) before it starts. The default limit follows it.

## 6. When it is worth it

A call copies its arguments and results and loads the function on the pool thread. A round trip costs tens of
microseconds, and copying a large table costs time on the reactor thread in proportion to its size. Offload work of a
millisecond or more, and keep short functions where they are. The fingerprint of a book is too small to offload one by
one: offload the whole catalogue, as the script does.

What the function allocates stays in the Lua state of the pool thread after it returns, until that thread runs Lua
again. A program can hold up to the pool size times the peak allocation of one call. A function that builds large data
drops its references to it, then calls `collectgarbage()`, before it returns.

When one core is not enough even with the pool, the answer is more processes, each with its own reactor:
[Run processes and pass connections](run-processes-and-pass-connections.md).

## Going further

- [Run processes and pass connections](run-processes-and-pass-connections.md): when the work is a program of its own,
  or you want more cores for the whole server.
- [Deadlines and cancellation](deadlines-and-cancellation.md): what a cancelled `offload` leaves behind, and the limits
  you set around it.
- [Concurrency](concurrency.md): the primitives that run several offloads at once, such as a few workers on a channel.
- [The concurrency model](concurrency-model.md): the reason offload exists.
- Reference: [`hecate.reactor`](../../reference/reactor/index.md).
