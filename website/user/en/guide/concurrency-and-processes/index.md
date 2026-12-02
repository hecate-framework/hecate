---
description: How does it do many things at once, and how do I control it?
order: 6
---

# Concurrency and processes

*How does it do many things at once, and how do I control it?*

A service spends most of its time waiting: for a network, a disk, a database. This part explains how hecate turns that
waiting into work for other clients, and how you take control of it: start several things at once, stop one that is
too slow, move a heavy calculation out of the way, and use more than one core.

Read the first page even if you have never seen code that waits. It starts from nothing, with timelines, and the other
four pages rest on it. Then read what your question needs.

```mermaid
flowchart TD
    M["1. The concurrency model<br/>what waiting is"] --> C["2. Run work at the same time"]
    C --> D["3. Deadlines and cancellation"]
    M --> O["4. Offload CPU-bound work"]
    O --> P["5. Run processes and pass connections"]
```

- [The concurrency model](concurrency-model.md): what a computation that waits is, what a coroutine and the reactor
  are, and why one process can serve thousands of clients. Start here.
- [Run work at the same time](concurrency.md): fetch a book from three services at once, take the first answer, share
  the work among a few workers, and keep a shared stock right.
- [Deadlines and cancellation](deadlines-and-cancellation.md): the service is slow. Stop waiting, and learn what a
  cancelled read, write or accept leaves behind.
- [Offload CPU-bound work](offload-cpu-bound-work.md): a calculation freezes every client. Move it to a thread of the
  pool and see what may cross.
- [Run processes and pass connections](run-processes-and-pass-connections.md): run a program, keep one alive, talk to
  it, and hand it a connection: the pieces behind several workers.

The code of these pages is the tested project `examples/bookshelf-concurrent` of the repository.
