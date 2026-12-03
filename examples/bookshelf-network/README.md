# bookshelf (network)

The scripts of the part "Down to the network" of the guide. A small bookshelf
worker speaks a line protocol (`FIND <isbn>` is answered by `OK <title>` or
`NONE`) over TCP, a Unix socket and TLS, and the scripts show the transport,
HTTP as bytes, names and the object model around it. Everything stays on the
loopback interface.

```sh
hecate run tour/lookup.lua      # connect and serve over TCP
hecate run tour/transport.lua   # back-pressure, half-close, cancellation
hecate run tour/datagrams.lua   # DNS, UDP and a Unix socket
hecate run tour/wire.lua        # HTTP as bytes, and what the server refuses
hecate run tour/names.lua       # two spellings of an author name
hecate run tour/classes.lua     # classes, a trait, an interface, finalisation
```

`tour/tls.lua` needs the native TLS module and the throwaway certificates of
`packages/net/tests/fixtures`, so it runs from a checkout of the repository.

`src/shelfnet/` is the protocol: the answer to a line, one connection, the
accept loop and the client call. The repository tests the scripts in CI:
`lua tools/run.lua test examples/bookshelf-network`.
