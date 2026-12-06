---
description: What is underneath? Connections, datagrams, TLS, Unicode and the object model, explained from the first principles up.
order: 7
---

# Down to the network

*What is underneath?*

Everything so far ran on top of something you never had to look at: bytes crossing a network, HTTP messages built from
them, encrypted sessions, text in many spellings, and one way of making objects. This part looks underneath, for the day
you write your own protocol, debug a connection, tune a limit or wonder what a promise of the framework rests on.

It is the most advanced part of the guide and the least visited, and it stays complete. No page assumes that you know
the protocol it discusses: each one starts by saying what the thing is, why it exists and how it works, and only then
shows the code. The code is the project `examples/bookshelf-network`: a small bookshelf worker that answers one line
with one line, over TCP, a local socket and TLS, plus scripts that show HTTP as bytes, author names and classes. All
networking stays on the loopback interface.

```mermaid
flowchart TD
    T["The transport model<br/>streams, suspension, back-pressure"] --> H["The HTTP model<br/>messages and limits"]
    T --> C["Connect and serve over TCP<br/>a worker of your own"]
    C --> U["UDP, local sockets, DNS<br/>the other transports"]
    C --> S["TLS, trust and security<br/>what it protects"]
    S --> L["TLS client and server<br/>encrypt the worker"]
    N["Normalise Unicode strings<br/>one author, one spelling"]
    O["The object model<br/>one way to make objects"]
```

The first two pages are essays. Read them first if you are curious about how it works; skip to the third if you want to
write code. The last two pages do not depend on the network at all.

- [The transport model](transport-model.md): what a network connection is, why a stream does not keep your messages
  apart, why a call suspends instead of calling you back, and what happens when the other side is slow, silent or
  rude.
- [The HTTP model](http-model.md): an HTTP request and its response byte by byte, where a message ends, how a
  connection lives, and why every limit of the server has the default it has.
- [Connect and serve over TCP](connect-and-serve-over-tcp.md): build the bookshelf worker: a line protocol, an accept
  loop that serves many clients, and what a client reads when nobody listens.
- [UDP, Unix sockets, named pipes and DNS](udp-pipes-and-dns.md): how a name becomes an address, when a datagram beats a
  stream, and how to serve a program on the same machine.
- [TLS, trust and security](tls-trust-and-security.md): what TLS protects and what it does not, how a client decides to
  trust a server, and the protections that have no switch.
- [TLS client and server](tls-client-and-server.md): put TLS under the worker, trust a private authority, require
  client certificates and read each failure.
- [Normalise Unicode strings](normalise-unicode-strings.md): why two author names that look the same are different
  bytes, and how to make them one.
- [The object model](object-model.md): why Hecate has exactly one way to make an object, and what a class, a trait and
  an interface are checked for.
