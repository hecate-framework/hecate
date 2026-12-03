---
description: What it means for a computation to wait, what a coroutine and the reactor are, why one process can serve thousands of clients, and the rules that keep it safe - suspension points, scopes, cancellation - explained from scratch, with timelines.
order: 1
---

# The concurrency model

*What does it mean that a computation waits, and how can one process serve many clients at once?*

You may never have written code that does several things at once. That is fine: this page starts from nothing. It
explains the problem, the two ideas hecate uses to solve it (the coroutine and the reactor), and the few rules that
keep the result safe. It has no recipe to copy. The next page,
[Concurrency](concurrency.md), has the recipes, and this one gives you the picture they rest on.

```mermaid
flowchart TD
    A["1. A computation<br/>that waits"] --> B["2. The coroutine"]
    B --> C["3. The reactor"]
    C --> D["4. Suspension points"]
    D --> E["5. Scopes"]
    E --> F["6. Cancellation"]
    F --> G["7. Several cores"]
```

## 1. A computation that waits

Take the bookshelf. To show a book, the application asks a library service for the title and a publisher service for
the number of pages. Each question is a request over the network. The library answers in 30 milliseconds, the publisher
in 10.

During those milliseconds your code does nothing. It sends the question and waits for the answer. The processor is idle,
because the answer is somewhere on the network. For a program that serves clients, almost all of its time is this
waiting: for the network, for a disk, for a database.

Here is what happens if the program does the two things one after the other, and a second client comes in meanwhile.

```mermaid
sequenceDiagram
    participant M as Your code
    participant L as Library
    participant P as Publisher
    M->>L: ask (30 ms)
    L-->>M: answer
    M->>P: ask (10 ms)
    P-->>M: answer
    Note over M: 40 ms, and the second client waited all along
```

A program that stops at every wait serves one client at a time and spends its life doing nothing. There are three
common ways out:

- **Threads.** The operating system runs several flows of code, each with its own stack. Each one may wait, the others
  go on. It works, but two threads can touch the same data at the same time, which is a source of subtle bugs, and
  each thread costs memory.
- **Callbacks.** You do not wait. You give a function to call when the answer arrives, and you return. Nothing is
  idle, but your code is cut into pieces, and a sequence of three steps becomes three nested functions.
- **Coroutines.** A flow of code that can pause itself at a wait and be continued later, on the same thread. The code
  keeps the shape of a sequence, and only one flow runs at any moment.

hecate uses the third. The rest of this page explains how.

## 2. The coroutine

A [coroutine](../../reference/glossary.md#concurrency) is a function that can pause in the middle and be resumed later
from the same place, with its variables intact. It is a feature of Lua itself: `coroutine.create` makes one,
`coroutine.resume` runs it until it pauses (`coroutine.yield`), and the next `resume` continues after the pause.

The script `tour/coroutines.lua` of the project `examples/bookshelf-concurrent` shows it with plain Lua, no hecate. Run
it from the project directory with `hecate run tour/coroutines.lua`.

<!-- example: examples/bookshelf-concurrent/tour/coroutines.lua -->
```lua
-- A coroutine is a function that can pause and be resumed, with plain Lua.
-- Run it from the project directory: `hecate run tour/coroutines.lua`.
local events = {}

-- A lookup that asks a service, then pauses until the answer is there.
local lookup = coroutine.create(function(isbn)
  events[#events + 1] = "asks about " .. isbn
  local answer = coroutine.yield("waiting for the library")
  events[#events + 1] = "resumed with " .. answer
  return "done"
end)

print(coroutine.resume(lookup, "9780441172719"))
-- Prints: true	waiting for the library
print(coroutine.status(lookup))
-- Prints: suspended
print(coroutine.resume(lookup, "Dune"))
-- Prints: true	done
print(table.concat(events, "; "))
-- Prints: asks about 9780441172719; resumed with Dune

-- Two lookups and a loop that resumes them: the smallest possible scheduler.
-- Each one runs until its first pause, so both questions are asked before
-- either answer is used.
local log = {}
local function new_lookup(name)
  return coroutine.create(function()
    log[#log + 1] = name .. " asks"
    coroutine.yield() -- the wait for the answer
    log[#log + 1] = name .. " has its answer"
  end)
end

local lookups = { new_lookup("library"), new_lookup("publisher") }
for _ = 1, 2 do
  for _, running in ipairs(lookups) do coroutine.resume(running) end
end
print(table.concat(log, "\n"))
-- Prints: library asks
-- publisher asks
-- library has its answer
-- publisher has its answer
```

Read the first four prints. The first `resume` runs the function until `yield`: the function asked about the ISBN, then
paused, and the value given to `yield` came back as the result of `resume`. The status is `suspended`: the coroutine
is not running and not finished. The second `resume` passes `"Dune"`, which becomes the result of `yield` inside the
function, and the function finishes. Notice that the events list shows the two halves of one function, with a pause
in between.

The second half of the script is the idea of the whole page. Two coroutines each start a lookup and pause. A loop
resumes both, so both questions are asked before either answer is used. That loop is a scheduler, the smallest
possible one. Nothing runs in parallel: one coroutine runs, pauses, then another runs. But no coroutine holds the
others up while it waits.

What is missing is the part that knows *when* an answer has arrived, so that the loop resumes a coroutine only when it
has something to do. That is the reactor.

## 3. The reactor

A [reactor](../../reference/glossary.md#concurrency) is that loop, made for real. Each hecate process runs one. It
asks the operating system to tell it when something is ready (a connection has data, a timer has expired, a file has
been read), and it resumes the coroutine that was waiting for it. Under the hood it is the event loop of libuv, which
hecate reaches through the `luv` binding.

```mermaid
flowchart TD
    R["Reactor<br/>(one per process)"] -->|"resumes"| C1["Coroutine A"]
    R -->|"resumes"| C2["Coroutine B"]
    C1 -->|"suspends: waits for I/O"| R
    C2 -->|"suspends: waits for a timer"| R
    OS["Operating system<br/>says what is ready"] --> R
```

Every unit of concurrent work in hecate is a coroutine run by the reactor: a request, a background job, a test. The
glossary calls such a unit a [computation](../../reference/glossary.md#concurrency). When a computation calls an
operation that has to wait, it **suspends**: the reactor registers the wait with the operating system, then runs
another computation. When the wait is over, the reactor resumes the first one, and the call returns its result.

This is why one thread can wait on thousands of connections at once. The waits overlap, and only the work between them
takes the processor.

### You never write `yield`

In the script above you called `coroutine.yield` yourself. With hecate you do not. The operations that wait suspend by
themselves:

```lua
local line = reader:read_line()
writer:write("echo: " .. line .. "\n")
```

The first line may suspend for a long time, and it still reads as a normal call that returns a value. There is no
callback, no `await`, and no special kind of function. A function that reads from a connection is called like any
other, and the functions that call it do not change. This is a design choice of hecate: the other style, where every
asynchronous function must be called with `await`, spreads that marking through all the callers of all the callers.
Here, concurrency shows in the code only where you ask for it, with `fork`, `join`, `select`, `deadline`, channels
and locks.

### What time looks like

`tour/waiting.lua` runs the two questions of section 1 on the real primitives, first one after the other, then at
the same time.

<!-- example: examples/bookshelf-concurrent/tour/waiting.lua -->
```lua
-- Two questions to two services, one after the other and then at the same
-- time. Run it from the project directory: `hecate run tour/waiting.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local sources = require("shelfwork.sources")

local isbn = "9780441172719"

-- A virtual clock: time jumps to the next timer instead of passing, so the
-- durations below are exact and the same on every run. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local events = {}
  local function ask(source)
    events[#events + 1] = "ask " .. source.name
    local entry = sources.fetch(source, isbn)
    events[#events + 1] = "got " .. source.name
    return entry
  end

  -- One after the other: the second question waits for the first answer.
  local started = reactor.now()
  ask(sources.library)
  ask(sources.publisher)
  print(("%s (%.2f s)"):format(table.concat(events, ", "), reactor.now() - started))
  -- Prints: ask library, got library, ask publisher, got publisher (0.04 s)

  -- At the same time: both questions are asked, then both answers awaited.
  events = {}
  started = reactor.now()
  local library = reactor.fork(ask, sources.library)
  local publisher = reactor.fork(ask, sources.publisher)
  reactor.join(library, publisher)
  print(("%s (%.2f s)"):format(table.concat(events, ", "), reactor.now() - started))
  -- Prints: ask library, ask publisher, got publisher, got library (0.03 s)
end)
```

The first print is the sequence of events: each question is asked and answered before the next one starts, and the
whole takes 0.04 s. In the second part, `reactor.fork` starts a computation and returns at once, and `reactor.join`
waits for both. Notice the order of the events: both questions are asked first, then the publisher answers (it is
faster), then the library. The whole takes 0.03 s, the time of the slowest question and not the sum.

(The script runs on a *virtual clock*: when every computation is waiting, time jumps to the next timer instead of
passing. That makes the durations exact and the output the same on every run, and it is also how you test code that
sleeps. In a program you call `reactor.run(main)`, which uses the real clock. [Concurrency](concurrency.md) explains `fork`
and `join` in depth.)

## 4. Suspension points

Because suspension is invisible in the code, hecate fixes the list of calls that may suspend, and documents it. A
[suspension point](../../reference/glossary.md#concurrency) is:

- every I/O operation: network, file system, child processes, signals, name resolution and `offload`;
- `join`, `select`, `sleep`, `scope`, `deadline` and `shield`;
- the operations of channels, semaphores, mutexes, monitors and conditions that have to wait.

Nothing else suspends. `fork` and `detach` start a computation without suspending. The reference marks each suspending
function `---@async`, and a test of the reactor checks that the marks match what the functions do.

Two consequences matter every day.

**A long calculation never suspends.** A loop that computes for two seconds, with no wait in it, holds the thread for
two seconds, and every other computation of the process waits. Suspension shares the thread only at the points where
a computation waits for something else. For a computation that is long because it *calculates*, hecate has
[`reactor.offload`](offload-cpu-bound-work.md).

**Some places cannot suspend.** Lua cannot pause a coroutine in the middle of the comparison function of `table.sort`,
in the replacement function of `string.gsub`, in a metamethod called from C, or while `require` loads a module. A
call that suspends in one of them raises `NonYieldableContextError`, with a message that says why. The same error
is raised at once if you call a suspending operation outside a coroutine that the reactor runs, so that nothing ever
freezes the thread silently. `reactor.run(fn)` is how you get into one: it runs `fn` in a managed coroutine and
returns when `fn` and everything it started have finished. An action of the HTTP server, and every test, already runs
in one.

### What stays safe between two suspension points

Coroutines run one at a time, so the code between two suspension points is never interrupted by another computation.
That is why most state needs no lock. It is also the trap: *across* a suspension point, state can change. A sequence
that reads a value, asks a database, then writes the value back can interleave with the same sequence in another
request. The framework discourages module-level mutable state for this reason, and
[Concurrency](concurrency.md) shows the failure on the bookshelf and its fix, the mutex.

## 5. Scopes: concurrency with a shape

`fork` starts a computation. What happens if the one that started it ends, or fails, while the new one still runs?
Without a rule, the computation is left behind, nobody sees its failure, and it may hold a connection forever. This is
the leak that *structured concurrency* removes: every forked computation belongs to a
[scope](../../reference/glossary.md#concurrency), and a scope has the shape of a block of code.

```mermaid
flowchart TD
    S["Scope of one request"] --> A["lookup: library"]
    S --> B["lookup: publisher"]
    S --> C["lookup: covers"]
    B -->|"fails"| X["the scope cancels<br/>the others and<br/>raises the failure"]
```

Four rules:

1. A scope does not end before all its computations have ended.
2. When a computation fails, its scope cancels the others and raises the failure. Errors go up.
3. When a scope is cancelled, every computation in it is cancelled. Cancellation goes down.
4. Work that must outlive its scope is started with `reactor.detach`, which puts it in the application scope. The
   escape is visible in the code.

`tour/scope.lua` shows the first three on the bookshelf: a lookup in a service that never answers, and another in a
service that is down.

<!-- example: examples/bookshelf-concurrent/tour/scope.lua -->
```lua
-- A scope owns the computations forked in it. Run it from the project
-- directory: `hecate run tour/scope.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

reactor.Reactor({ clock = "virtual" }):run(function()
  local events = {}
  local slow
  local ok, err = pcall(reactor.scope, function(scope)
    slow = scope:fork(function()
      -- Runs when this computation ends, however it ends.
      local _ <close> = setmetatable({}, {
        __close = function() events[#events + 1] = "the library lookup is cleaned up" end,
      })
      reactor.sleep(5) -- a service that does not answer
    end)
    scope:fork(function()
      reactor.sleep(0.01)
      error("archive: connection refused", 0)
    end)
    -- The function of the scope ends here, but the scope does not: it waits
    -- for both computations.
  end)
  print(ok, err)
  -- Prints: false	archive: connection refused
  print(slow:state(), core.is_instance_of(select(2, pcall(slow.value, slow)), core.CancellationError))
  -- Prints: cancelled	true
  print(events[1])
  -- Prints: the library lookup is cleaned up
end)
```

Read the prints in order. The scope raised the error of the failing computation, even though the function that
opened the scope had already returned: the scope waited for its two computations. The slow lookup is `cancelled`,
and asking its value raises a `CancellationError`. And its cleanup ran: the `<close>` variable closed as the
computation unwound. That is the guarantee behind rule 3, and the next section explains it.

The HTTP server runs each request in a scope of its own. A computation that your action forks cannot outlive the
request unnoticed: the request is not finished until it ends, and a shutdown cancels it once the grace period is over.

The design follows the literature on structured concurrency (Sústrik 2016; the *nursery* of Smith 2018). The
vocabulary follows Conway (`fork`, `join`) and Hoare (`select`, channels).

## 6. Cancellation is a request

[Cancellation](../../reference/glossary.md#concurrency) never interrupts a computation in the middle of a line. It is
a request that is delivered at the next suspension point of the computation: the call that waits raises a
`CancellationError` (a `DeadlineExceededError` when a [deadline](../../reference/glossary.md#concurrency) is the
cause). The error is raised again at every later suspension point of the cancelled scope until the computation ends.
A computation that never suspends is never cancelled.

Because the cancellation is an error, the `<close>` variables of the computation close as it unwinds, and your cleanup
runs. But that cleanup cannot itself wait, since each wait would raise again. For cleanup that must wait, such as
flushing a buffer or saying goodbye to a peer, there is `reactor.shield`. The page
[Deadlines and cancellation](deadlines-and-cancellation.md) shows both and what each cancelled operation leaves behind.

The kernel never turns a cancellation or a deadline error into problem details: they belong to the scope that raised
them.

## 7. Values that follow a computation, and several cores

Some values concern every computation of a request, such as a request id for the logs. Passing them through every
function is noise. The [ambient context](../../reference/glossary.md#concurrency) binds a value for a computation
and for what it forks (`reactor.with_ambient`, `reactor.ambient`). Bindings are immutable, and it is an exception
to explicit passing, kept for cross-cutting values. `log.bind` uses it.

One reactor runs on one thread, so one core. To use several, hecate runs several processes, each with its own reactor
and nothing shared: the [workers](../../reference/glossary.md#concurrency) of a multi-process server. A thread would
need a Lua state of its own and a copy of every value that crosses, so hecate has no threads that run your Lua code
freely. The one exception is `reactor.offload`, for work that calculates: a self-contained function runs in a separate
Lua state on the thread pool of libuv, and its arguments and results are copied.

```mermaid
flowchart TD
    P["Primary process"] --> W1["Worker 1<br/>own reactor"]
    P --> W2["Worker 2<br/>own reactor"]
    W1 --> T["thread pool<br/>(offload)"]
```

> [!NOTE] See more: using the cores
> [Offload CPU-bound work](offload-cpu-bound-work.md) shows the thread pool on the bookshelf, and
> [Run processes and pass connections](run-processes-and-pass-connections.md) shows the primitives that
> [multi-process serving](../ship-it/multi-process-serving.md) is built on.

## Going further

- [Concurrency](concurrency.md): fork, join, select, channels and the mutex, on a bookshelf that fetches a book from
  several sources at once.
- [Deadlines and cancellation](deadlines-and-cancellation.md): bound a call in time, and know what a cancelled read,
  write or connect leaves behind.
- [Offload CPU-bound work](offload-cpu-bound-work.md): what to do when the slow part is calculation, not waiting.
- [Run processes and pass connections](run-processes-and-pass-connections.md): child programs, message pipes and the
  hand-over of connections.
- [The transport model](../down-to-the-network/transport-model.md): the same suspension on streams and connections.
- Reference: [`hecate.reactor`](../../reference/reactor/index.md).
