---
description: Run another program from a hecate process to completion or keep it alive, talk to it over a message pipe, hand it an open connection, and know the primitives that multi-process serving is built on - spawn, run_process, Peer, hand-over, reuseport and signals.
order: 5
---

# Run processes and pass connections

*How do I run another program from my application, talk to it, and give it a connection?*

One reactor uses one core. When the bookshelf needs more, or needs to run a program that is not Lua, it uses other
processes: a program that exports the catalogue, a checker that validates ISBNs all day, a worker that serves some
of the connections. This page shows the primitives of `hecate.reactor` for that: run a program and capture its
output, keep one alive and exchange messages with it, and pass it an open connection.

These are also the pieces on which hecate's own multi-process server is built. If you only want to serve with several
workers, you do not need this page: see
[Multi-process deployment](../ship-it/multi-process-deployment.md).

> [!NOTE] See more: primary and workers
> A [primary](../../reference/glossary.md#concurrency) process starts and supervises [workers](../../reference/glossary.md#concurrency).
> Each worker has its own reactor and shares nothing with the others. The primary can hand each accepted connection
> to a worker through a [message pipe](../../reference/glossary.md#concurrency).
> [Multi-process serving](../ship-it/multi-process-serving.md) explains the design and the two ways workers
> obtain connections.

```mermaid
flowchart TD
    P["Your process<br/>(primary)"] -->|"run_process:<br/>runs, captures, ends"| E["export program"]
    P -->|"spawn + message pipe:<br/>stays alive"| C["checker program"]
    P -->|"hand-over:<br/>an open connection"| W["worker"]
```

Words first. In hecate, to [spawn](../../reference/glossary.md#concurrency) means to start an operating-system process.
Starting a [coroutine](../../reference/glossary.md#concurrency) is a `fork`, never a spawn. Neither `run_process` nor
`spawn` starts a shell: you give the program and a list of arguments, so there is no quoting to get wrong.

The code is the project `examples/bookshelf-concurrent`. The programs it runs are the Lua interpreter itself
(`arg[-1]`), so that the scripts need nothing installed. In your code you name the program you want.

## 1. Run a program to completion

`reactor.run_process(program, args, options)` starts the program, suspends the computation until the program ends,
and returns `{ code, signal, stdout, stderr }`: the exit code, the terminating signal (0 if none), and everything
the program wrote on its two output streams. It is the call for an export, a conversion, a `git` command.

> [!WARNING] The output is kept in memory
> `run_process` holds everything the program writes in memory until the program ends, and it has no size limit. A program
> that writes without end, or a very large amount, exhausts the memory of your process. Use it for programs whose output
> is small. If a program can write a lot, have it write to a file (most take an argument for that) and read the file in
> pieces.

<!-- example: examples/bookshelf-concurrent/tour/run_process.lua -->
```lua
-- Run a program to completion and capture what it writes. Run it from the
-- project directory: `hecate run tour/run_process.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

-- The program is the Lua interpreter that runs this file (`arg[-1]`), so that
-- the script needs nothing installed. Yours is the program you want to run.
local LUA = arg[-1]

reactor.run(function()
  -- A program that runs to completion: its output is captured.
  local export = reactor.run_process(LUA, {
    "-e", "print('9780441172719,Dune'); io.stderr:write('1 book\\n'); os.exit(0)",
  })
  print(export.code, export.signal)
  -- Prints: 0	0

  -- (Windows ends its lines with "\r\n": strip both.)
  print(("stdout: %s | stderr: %s"):format(export.stdout:gsub("\r?\n$", ""), export.stderr:gsub("\r?\n$", "")))
  -- Prints: stdout: 9780441172719,Dune | stderr: 1 book

  -- A program that exits with an error code is not an error of the call: the
  -- code is in the result.
  local failed = reactor.run_process(LUA, { "-e", "os.exit(3)" })
  print(failed.code)
  -- Prints: 3

  -- A program that cannot be started raises.
  local ok, err = pcall(reactor.run_process, "no-such-program-on-this-machine")
  print(ok, core.name(err))
  -- Prints: false	IoError
end)
```

Read the prints. The program wrote one line to each stream, and both were captured, with the exit code 0 and no
signal. A program that exits with code 3 is not a failure of the call: `run_process` returns normally and the code
is in the result, so you decide what a non-zero code means. Only a program that cannot be started at all raises, with
`IoError`.

The options are `env` (variables added to the environment the child inherits) and `cwd` (its working directory; a
relative program name then depends on it). If the computation is cancelled, for example by a deadline, the child is
terminated, and the call raises after the child has been reaped.

## 2. Keep a child alive

`reactor.spawn(program, args, options)` starts the child and returns a `Process` at once. Use it for a program that
stays alive and that you talk to. Its options are `env`, `cwd`, `stdout` and `stderr` (`"inherit"`, the default, or
`"ignore"`), `ipc` (`true` opens a message pipe to the child) and, on Unix, `own_group`: the child gets a process
group of its own, so that a Ctrl+C sent to the terminal's foreground group reaches only you, and you decide whether
to forward it.

The `Process` has:

- `pid`, the identifier given by the operating system;
- `wait()`, which suspends until the child exits and returns `{ code, signal }`. Several computations may wait.
  Cancelling a wait leaves the child running;
- `kill(signal?)`, which sends a signal (`"sigterm"` by default; `"sigkill"` cannot be caught) and does not suspend;
- `is_running()`;
- `ipc`, the message pipe, when you asked for one.

You own the child. Wait for it or kill it, and close `process.ipc` when you are done. `kill` is a signal, not the
cancellation mechanism: cancelling the computation that waits does not stop the child. `kill` does nothing for a
child that has already exited. An invalid signal raises `IoError`.

A running child keeps the reactor alive, so waiting for it with nothing else pending is not a deadlock. But
`reactor.run` returns when its main computation ends, whether or not a child still runs. Wait for your children, or
kill them, before the main computation ends.

> [!WARNING] Relative search paths
> A child that is another Lua process finds its modules through `package.path`. That path may hold relative entries,
> which stop working when you set `cwd`. Make them absolute, or pass `package.path` and `package.cpath` to the child
> through `LUA_PATH_5_5` and `LUA_CPATH_5_5` in `env`, as the scripts do.

## 3. Talk to a child over a message pipe

A message pipe is a framed connection between two processes. It carries string messages and, optionally, an open
connection. (It is not a *channel*, which is for coroutines of one process, and not a `PipeStream`, which is a local
stream socket.) Start the child with `ipc = true`. The parent uses `process.ipc`, a `Peer`; the child reaches its end
with `reactor.ipc.parent()`.

The example is a checker of ISBNs. The child reads ISBNs from the parent and answers `valid` or `invalid` from the
check digit, until the parent closes the pipe.

<!-- example: examples/bookshelf-concurrent/tour/checker.lua -->
```lua
-- Keep a checker process running and talk to it over a message pipe. Run it
-- from the project directory: `hecate run tour/checker.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- The child is the Lua interpreter that runs this file (`arg[-1]`), so that the
-- script needs nothing installed. Yours is the program you want to keep.
local LUA = arg[-1]

-- The checker: reads ISBNs from its parent until the parent closes the pipe,
-- and answers whether the check digit of each one is right.
local CHECKER = [[
local reactor = require('hecate.reactor')
reactor.run(function()
  local parent = reactor.ipc.parent()
  while true do
    local isbn = parent:receive()
    if isbn == nil then break end -- the parent closed the pipe
    local sum = 0
    for i = 1, 13 do
      sum = sum + tonumber(isbn:sub(i, i)) * (i % 2 == 1 and 1 or 3)
    end
    parent:send(sum % 10 == 0 and 'valid' or 'invalid')
  end
end)
]]

reactor.run(function()
  -- A child that stays alive, with a message pipe to it.
  local process = reactor.spawn(LUA, { "-e", CHECKER }, {
    ipc = true,
    env = { LUA_PATH_5_5 = package.path, LUA_CPATH_5_5 = package.cpath },
  })
  local peer <close> = assert(process.ipc)
  for _, isbn in ipairs({ "9780441172719", "9780141439587", "9780441172710" }) do
    peer:send(isbn)
    print(isbn, (peer:receive()))
    -- Prints: 9780441172719	valid
    -- 9780141439587	valid
    -- 9780441172710	invalid
  end

  -- Closing our end tells the child that we are gone: its `receive` returns
  -- nil, it ends, and `wait` gives its status.
  peer:close()
  local status = process:wait()
  print(status.code, process:is_running())
  -- Prints: 0	false
end)
```

The three ISBNs came back in order, each answered by the other process. The last one ends in 0 instead of 9, so its
check digit is wrong. After the loop, `peer:close()` told the child that its parent was gone: its `receive` returned
`nil`, the loop ended, the child exited, and `wait` gave the exit code 0 and `is_running()` is now `false`.

Both ends use the same methods:

- `peer:send(message, stream?, options?)` suspends until the message is handed to the operating system.
- `peer:receive()` suspends and returns `message, stream?`. It returns `nil` when the other end has closed the pipe.
  This is how a child learns that its parent is gone. (The script wraps the call in parentheses to print only the
  message.)
- `peer:close()` is idempotent and never suspends. A peer is `<close>`-able.

`reactor.ipc.parent()` returns `nil` in a process that was not started with a message pipe, and the same peer on every
call. Messages that the child sent before it exited stay readable until you close `process.ipc`.

A message is a string of at most 16 MiB. Pass `{ max_message = n }` to `reactor.Peer` or to `reactor.ipc.parent` for
another limit, lower or higher, up to 4294967295 bytes. Serialise structured data yourself, for example as JSON:
`hecate.reactor` has no dependency on a JSON library.

Only one computation may receive at a time: a second one raises `StateError`. A cancelled `receive` keeps the peer
open and loses nothing; a cancelled `send` closes it, because the amount sent is unknown. A process that the child
starts in turn gets neither the pipe nor the variable that announces it: only the child started with `ipc = true` can
talk to its parent.

The errors are `TransportError`: `EPROTO` for a malformed frame (the peer is closed), `EPIPE` for a pipe that ends in
the middle of a frame, `EBADF` for a closed peer, `ECANCELED` for a computation that was waiting while the peer
closed. The page of [`Peer`](../../reference/reactor/Peer.md) lists each one.

## 4. Hand a connection to a worker

`peer:send(message, stream)` passes an open `TcpStream` together with a message. The `receive` of the other end
returns both. From then on only the receiver owns the connection: the sender's copy is closed when the
[hand-over](../../reference/glossary.md#concurrency) completes. This is how a primary gives accepted connections to
its workers.

```mermaid
sequenceDiagram
    participant R as Reader
    participant P as Primary
    participant W as Worker
    R->>P: connects
    P->>P: accept
    P->>W: send("reader 1", connection)
    W->>R: writes on the connection
    W-->>P: "done" (acknowledgement)
```

<!-- example: examples/bookshelf-concurrent/tour/hand_over.lua -->
```lua
-- A primary accepts connections and hands them to a worker process. Run it
-- from the project directory: `hecate run tour/hand_over.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- The worker: receives a message and a connection, answers on the
-- connection, and tells its primary that it is done.
local WORKER = [[
local reactor = require('hecate.reactor')
reactor.run(function()
  local primary = reactor.ipc.parent()
  while true do
    local message, connection = primary:receive()
    if message == nil then break end -- the primary closed the pipe
    connection:write('worker: ' .. message .. ' served\n')
    connection:close()
    primary:send('done')
  end
end)
]]

reactor.run(function()
  local listener <close> = reactor.listen_tcp("127.0.0.1", 0)
  local port = listener:local_address().port

  -- Two readers connect and wait for an answer.
  local readers = {}
  for n = 1, 2 do
    readers[n] = reactor.fork(function()
      local connection <close> = reactor.connect_tcp("127.0.0.1", port)
      return connection:read()
    end)
  end

  local process = reactor.spawn(arg[-1], { "-e", WORKER }, {
    ipc = true,
    env = { LUA_PATH_5_5 = package.path, LUA_CPATH_5_5 = package.cpath },
  })
  local peer <close> = assert(process.ipc)

  -- The primary accepts each connection and hands it over with a message.
  -- Then it waits for the acknowledgement before it goes on: the hand-over
  -- is complete only then.
  for n = 1, 2 do
    peer:send("reader " .. n, listener:accept())
    print((peer:receive()))
    -- Prints: done
    -- done
  end

  -- Which client connects first is not specified, so the two answers are
  -- sorted before they are printed.
  local first, second = reactor.join(readers[1], readers[2])
  local answers = { (first:gsub("\n$", "")), (second:gsub("\n$", "")) }
  table.sort(answers)
  print(answers[1], answers[2])
  -- Prints: worker: reader 1 served	worker: reader 2 served

  peer:close()
  process:wait()
end)
```

Two readers connected to the primary. For each, the primary accepted the connection and sent it with a message; the
worker wrote its answer straight to the reader and closed the connection; the primary waited for the `done` before it
went on. Notice what the readers received: an answer written by the other process, on a connection that the primary
had accepted.

The rules:

- Only a `TcpStream` can be handed over, and it must be open. It must not have been read: bytes it already received
  would stay in the sender, so `send` refuses a stream on which `read` was called, with `ArgumentError`.
- Using the stream in the sender after the hand-over raises `TransportError` with `EBADF`. With
  `{ keep_open = true }` as third argument, the sender keeps the stream open and closes it itself.
- A stream in flight in the message pipe is held by no process, and macOS may discard it when another Unix socket
  closes. A sender that cannot lose a connection therefore keeps the stream until the receiver has acknowledged it
  with a message, as the script does. The kernel of the framework does the same.

> [!WARNING] Windows
> The operating system duplicates the socket for the receiver, and the duplicate is valid only while the sender's
> socket is open. The sender closes it as soon as `send` returns, which can be before the receiver calls `receive`.
> Have the receiver acknowledge with a message, and do not let the sender exit before the acknowledgement arrives.

## 5. Share a port instead

The other way to feed several processes is to let each listen on the same port, with the `reuseport` option of
`reactor.listen_tcp` and `net.listen`: the kernel balances the connections. It needs a luv that exposes `reuseport` for
TCP, which luv 1.53 does not (OQ-43): the call then raises `TransportError` with `ENOTSUP`. Test first, and fall back
to one process that accepts and hands each connection over, as above:

```lua
if reactor.supports_reuseport() then
  -- Every worker does this.
  listener = reactor.listen_tcp("0.0.0.0", 8080, { reuseport = true })
else
  -- The primary accepts and passes each connection to a worker with
  -- peer:send(message, stream).
end
```

Where it works, `supports_reuseport()` says nothing about balance: macOS accepts the flag and does not balance.
`reactor.supports_spawn()` and `reactor.supports_handle_passing()` are the same kind of check for the primitives of this
page. They return `true`, or `false` and a reason, and they start nothing, so a test can skip itself where they say
`false`.

When you build on these primitives yourself, supervision is yours to write: readiness, restarts, shutdown. An
`Application` started with more than one worker supervises them itself.

## 6. Do not lose a signal between two waits

A child, or the whole application, is stopped by signals: `SIGTERM` from a container platform, `SIGINT` from Ctrl+C.
`reactor.wait_signal(name, ...)` suspends until one of the named signals arrives and returns its name. It watches only
while it waits: a signal delivered between two calls takes the default action, which ends the process.

To handle signals in a loop, create a watcher once with `reactor.watch_signals("sigint", "sigterm")` and call
`watcher:wait()` in the loop. The watcher owns its handles until `close` (it is `<close>`-able), queues up to 16
signals that arrive while nobody waits (a name already queued is not queued twice), and survives the cancellation of
a waiting computation.

## 7. Platform differences

On Windows:

- `kill` supports `SIGTERM`, `SIGKILL`, `SIGINT` and `0` only; any other signal fails with `ENOSYS`. The first three
  end the process at once, with no chance to clean up.
- A child ended by `kill` reports `code` 1 and `signal` 0. Detect a crash or a kill by `code` there: `signal` is
  meaningful only on Unix.
- A program is looked up in the working directory first, then in `PATH`, so a relative program name depends on `cwd`.
- A `.cmd` or `.bat` script cannot be started directly, and is not found without its extension. Run `cmd.exe` with
  `/c` and the script.
- `"inherit"` needs a valid standard output and error in your process. A service without them passes `"ignore"`.
- Environment variable names are case-insensitive in `env`.

## Going further

- [Multi-process serving](../ship-it/multi-process-serving.md): how the framework uses these primitives, and the two
  strategies to give workers their connections.
- [Multi-process deployment](../ship-it/multi-process-deployment.md): start a server with several workers, with
  graceful shutdown and health checks.
- [Deadlines and cancellation](deadlines-and-cancellation.md): what cancelling a `run_process`, a `wait` or a `send`
  leaves behind.
- [Offload CPU-bound work](offload-cpu-bound-work.md): when a thread of the pool is enough and no process is needed.
- [Connect and serve over TCP](../down-to-the-network/connect-and-serve-over-tcp.md): the connections that you hand over.
- Reference: [`reactor.spawn`](../../reference/reactor/functions/spawn.md),
  [`reactor.run_process`](../../reference/reactor/functions/run_process.md),
  [`Process`](../../reference/reactor/Process.md), [`Peer`](../../reference/reactor/Peer.md),
  [`reactor.ipc`](../../reference/reactor/ipc.md).
