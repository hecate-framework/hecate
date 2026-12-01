---
description: How does it do many things at once, and how do I control it?
order: 6
---

# Concurrency and processes

*How does it do many things at once, and how do I control it?*

Deadlines and cancellation, work that must not block, and child processes. Read the concurrency model first.

- [The concurrency model](concurrency-model.md): How hecate runs concurrent code - one reactor per process, coroutines that suspend transparently, the exact list of suspension points, structured concurrency with scopes, cooperative cancellation and processes for several cores.
- [Concurrency: fork, join, select, deadlines, channels and shared state](concurrency.md): Run work concurrently with hecate.reactor - fork and join, scopes, select, deadlines, channels, and a mutex to protect state shared across suspension points.
- [Deadlines and cancellation on streams](deadlines-and-cancellation.md): Bound connects, reads, writes and accepts with reactor.deadline, and know what each cancelled operation leaves behind.
- [Offload CPU-bound work to the thread pool](offload-cpu-bound-work.md): Run CPU-bound Lua functions on the libuv thread pool with reactor.offload, so the reactor keeps serving other computations.
- [Run child processes and pass connections between processes](run-processes-and-pass-connections.md): Run programs to completion or keep them running with hecate.reactor, talk to a child over a message pipe and hand it an open connection.
