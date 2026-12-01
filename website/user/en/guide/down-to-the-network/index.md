---
description: What is underneath?
order: 7
---

# Down to the network

*What is underneath?*

Advanced and less visited topics: TCP, UDP, DNS, TLS, Unicode, and the essays that explain the HTTP message model, the transport model, TLS trust and the object model.

- [Connect and serve over TCP](connect-and-serve-over-tcp.md): Connect to a TCP server, accept connections, read and write lines, half-close a connection and resolve host names with hecate.net.
- [UDP, Unix sockets, named pipes and DNS](udp-pipes-and-dns.md): Exchange UDP datagrams, listen on Unix sockets and Windows named pipes, and resolve host names with hecate.net.
- [TLS client and server](tls-client-and-server.md): Open TLS connections with the system trust store or a private CA, serve TLS with the two-step accept, negotiate ALPN, require client certificates and read TLS errors.
- [Normalise Unicode strings](normalise-unicode-strings.md): Put UTF-8 strings in Normalization Form C or D with hecate.unicode, compare names that look the same, read the errors and know which Unicode version is in use.
- [The HTTP model](http-model.md): How hecate.http models messages, runs a connection from accept to close, bounds every resource, and why its limits have the defaults they have.
- [The transport model](transport-model.md): How hecate moves bytes over the network: streams, suspension instead of callbacks, back-pressure, half-close, buffering, cancellation rules and why close never suspends.
- [TLS trust and security defaults](tls-trust-and-security.md): Why hecate verifies TLS servers with the operating system's verifier, what ca_pem adds, what cannot be disabled, and the platform caveats on revocation and certificate lifetime.
- [The object model: classes, traits, interfaces](object-model.md): Why hecate has one object model, and how it works - classes with single inheritance, traits with explicit conflicts, interfaces checked at finalisation, value classes and the error hierarchy.
