---
description: Open TLS connections with the system trust store or a private authority, serve the bookshelf worker over TLS with the two-step accept, negotiate a protocol with ALPN, require client certificates, close cleanly and read TLS errors.
order: 6
---

# TLS client and server

*How do I encrypt a connection of my own: connect to a TLS server, serve TLS, and know what a failure means?*

[Connect and serve over TCP](connect-and-serve-over-tcp.md) built the bookshelf worker on plain TCP. Anyone on the path
can read that conversation. This page puts TLS under it, with the same worker and the same protocol.

> [!NOTE] See more: what TLS promises
> TLS encrypts the stream, detects changes, and lets the client check that the server holds a certificate for the name it
> asked, signed by an authority it trusts. [TLS, trust and security](tls-trust-and-security.md) explains the handshake,
> the chain of certificates, the trust store and each protection, and why none of them can be switched off.

TLS is provided by [rustls](https://github.com/rustls/rustls) inside a native module. Build it once with
`lua tools/run.lua build-native net`. Without it, `net.tls.available()` returns `false` and the reason, and every TLS
call raises `TlsError` with `context.reason` set to `"native_missing"`.

```mermaid
flowchart TD
    A["shelfnet worker<br/>FIND, OK, NONE"] --> B["TlsStream<br/>handshake, encryption"]
    B --> C["TcpStream"]
    C --> D["network"]
```

## 1. Connect to a public server

With no option, `net.connect_tls` verifies the server certificate against the operating system's trust store. A public
server works as is:

```lua
local stream <close> = net.connect_tls("example.org", 443, { alpn = { "http/1.1" } })
```

The host is also the server name. It is sent as SNI, and the certificate must match it. Pass `server_name` when you
connect to an address but the certificate names a host. There is no option to skip a check: see
[what cannot be disabled](tls-trust-and-security.md).

## 2. Trust a private authority

A private service, or a test, has a certificate from an authority the system does not know. `ca_pem` adds that
authority to the trust store; `system_roots = false` trusts only it. The script below starts the bookshelf worker over
TLS, connects with the throwaway authority of the repository's tests, and asks for a book:

<!-- example: examples/bookshelf-network/tour/tls_lookup.lua -->
```lua
-- The bookshelf worker over TLS: the conversation of `tour/lookup.lua`,
-- encrypted. Repository only: it needs the native TLS module
-- (`lua tools/run.lua build-native net`) and the throwaway certificates of
-- `packages/net/tests/fixtures`: run it from a checkout of the repository.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")
local tls = require("shelfnet.tls")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local serving = reactor.fork(tls.serve, listener, { ["9780441172719"] = "Dune" }, "server.pem", "server.key")

  -- The client trusts the authority that signed the certificate of the server,
  -- and nothing else; both sides agree on the application protocol.
  local client <close> = net.connect_tls("localhost", listener:local_address().port, {
    family = "inet", ca_pem = tls.fixture("ca.pem"), system_roots = false, alpn = { "shelf-line" },
  })
  print(client:version(), client:alpn())
  -- Prints: TLSv1.3	shelf-line
  print(shelfnet.find(client:reader(), client:writer(), "9780441172719"))
  -- Prints: OK Dune

  -- A clean end: `close_notify` tells the worker that nothing was cut.
  client:shutdown()
  serving:cancel()
end)
```

The first print shows what the handshake agreed on: TLS 1.3, and the application protocol `shelf-line` that both sides
asked for (ALPN). The second is the conversation of the plain worker, unchanged: `shelfnet.find` takes a reader and a
writer, and does not know that the bytes are encrypted. The client ends with `shutdown()`, which sends `close_notify`
(see [Close a TLS stream](#6-close-a-tls-stream)). `system_roots = false` requires `ca_pem`.

### Reuse a configuration

Building a client configuration loads the system store, which is the costly part. With the default trust (system roots,
no `ca_pem` and no client certificate), `connect_tls` builds that configuration once per ALPN list and reuses it. With
any other trust option, it builds a new one on every call. To connect many times with such options, build it once with
`net.tls.client_config(options)` and pass it as `tls_config`:

```lua
local config = net.tls.client_config({ ca_pem = ca, system_roots = false })
local stream <close> = net.connect_tls(host, port, { tls_config = config })
```

`tls_config` cannot be combined with `ca_pem`, `system_roots`, `cert_pem`, `key_pem` or `alpn`: those belong to the
configuration.

## 3. Serve TLS

A server first builds a configuration from its certificate chain and key with `net.tls.server_config`, then accepts
connections in two steps, on purpose: `listener:accept()` returns the TCP stream, and `net.tls.accept(stream, config)`
runs the handshake of that one connection and takes ownership of the stream (if the handshake fails, the stream is
closed). This is the server of the script above:

<!-- example: examples/bookshelf-network/src/shelfnet/tls.lua -->
```lua
--- TLS helpers of the tour: throwaway certificates and a worker over TLS.
--- Repository only: the certificates are the test fixtures of `hecate.net`
--- and the native TLS module must be built
--- (`lua tools/run.lua build-native net`).
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")

local tls = {}

local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]") or "."

--- The text of a throwaway certificate or key of the tests of `hecate.net`.
---@param name string
---@return string
function tls.fixture(name)
  local file = assert(io.open(here .. "/../../../../packages/net/tests/fixtures/" .. name, "rb"))
  local pem = file:read("a")
  file:close()
  return pem
end

--- Serves the lookup protocol over TLS with the given certificate and key,
--- one computation per connection: the handshake is bounded, and never runs
--- in the accept loop. Cancel its future to stop it.
---@param listener hecate.net.TcpListener
---@param catalogue shelfnet.Catalogue
---@param certificate string  the name of a fixture
---@param key string  the name of a fixture
function tls.serve(listener, catalogue, certificate, key)
  local config = net.tls.server_config({
    cert_pem = tls.fixture(certificate), key_pem = tls.fixture(key), alpn = { "shelf-line" },
  })
  while true do
    local connection = listener:accept()
    reactor.fork(function()
      local ok, peer = pcall(net.tls.accept, connection, config, { handshake_timeout = 5 })
      if not ok then return end
      shelfnet.serve_connection(peer, catalogue)
    end)
  end
end

return tls
```

Notice that the handshake runs inside `reactor.fork`, one computation per connection, and is bounded by
`handshake_timeout`.

> [!TIP] Fork the handshake
> Never run the handshake in the accept loop itself. A client that connects and then says nothing would stall every
> other client for up to 60 seconds. Fork one coroutine per connection and run `tls.accept` inside it.

The handshake is bounded anyway: 60 seconds by default for `tls.accept`, and 10 for `connect_tls` and `tls.connect`.
On expiry, the stream is closed and `DeadlineExceededError` is raised. A server can read the name a client asked for
with `stream:requested_server_name()`, but it does not select a certificate from it: there is one certificate chain per
configuration. `stream:alpn()` returns the protocol both sides agreed on, or `nil` if none was offered.

## 4. Require client certificates

Mutual TLS asks the client to prove who it is. On the server, pass `client_ca_pem`: the authority that signed the client
certificates. Clients then need `cert_pem` and `key_pem`. The example forks the handshake of every connection, bounds
it, and welcomes the client:

<!-- example: packages/net/examples/hecate.net.tls.server_config.lua -->
```lua
-- A TLS server that requires client certificates (mutual TLS). `client_ca_pem`
-- names the authority that signed the client certificates. The accept loop
-- forks the handshake of each connection and bounds it with
-- `handshake_timeout`, so that one silent client cannot stall it. Needs the
-- native TLS module (`lua tools/run.lua build-native`).
local reactor = require("hecate.reactor")
local net = require("hecate.net")

local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]") or "."
local function fixture(name)
  local file = assert(io.open(here .. "/../tests/fixtures/" .. name, "rb"))
  local pem = file:read("a")
  file:close()
  return pem
end

reactor.run(function()
  local config = net.tls.server_config({
    cert_pem = fixture("server.pem"), key_pem = fixture("server.key"), client_ca_pem = fixture("ca.pem"),
  })
  local listener <close> = net.listen("127.0.0.1", 0)
  local acceptor = reactor.fork(function()
    while true do
      local connection = listener:accept()
      reactor.fork(function()
        -- The handshake owns `connection`: it is closed if the handshake fails.
        local ok, peer = pcall(net.tls.accept, connection, config, { handshake_timeout = 5 })
        if not ok then return end
        local reader, writer = peer:reader(), peer:writer()
        writer:write("welcome " .. reader:read_line() .. "\n")
        writer:flush()
        peer:read() -- until the client's close_notify
        peer:close()
      end)
    end
  end)
  local client <close> = net.connect_tls("localhost", listener:local_address().port, {
    family = "inet", ca_pem = fixture("ca.pem"), system_roots = false,
    cert_pem = fixture("client.pem"), key_pem = fixture("client.key"),
  })
  local reader, writer = client:reader(), client:writer()
  writer:write("alice\n")
  writer:flush()
  print(reader:read_line())
  -- Prints: welcome alice
  client:shutdown()
  acceptor:cancel()
end)
```

The server printed nothing; the client printed the welcome, so the handshake succeeded in both directions. A client
without a certificate from that authority fails the handshake instead.

### Check revocation

Without `client_crl_pem`, the server does not check client certificates for revocation. To reject a revoked one, pass
one or more certificate revocation lists (PEM) in `client_crl_pem`, together with `client_ca_pem`. The limits: an
intermediate authority needs its own list in the same PEM string, or the certificates it issued are denied (an unknown
revocation status is denied); the expiry of a list is not enforced; and the lists are read once, so build a new
configuration to load a newer one.

## 5. Choose the protocol with ALPN

ALPN lets the two sides agree on an application protocol during the handshake. Pass `alpn = { "shelf-line" }` on both
sides. When the lists share nothing, the handshake fails with the reason `alpn_mismatch`; when it succeeds,
`stream:alpn()` tells each side the result, as the first print above showed. HTTP over TLS uses it to choose
`http/1.1`.

## 6. Close a TLS stream

TLS ends cleanly with a `close_notify` alert ([RFC 8446](https://www.rfc-editor.org/rfc/rfc8446), section 6.1).
`close()` never suspends, so it cannot send one. Call `shutdown()` first, then let `<close>` run:

```lua
stream:shutdown() -- sends close_notify; suspends
```

On the receiving side, `read` returns `nil` after the peer's `close_notify`. When the transport ends without it, `read`
raises `TlsError` with the reason `truncated`, because the data may be incomplete (the last cases of the script in
[TLS, trust and security](tls-trust-and-security.md) show it).

## 7. Read a TLS error

A failed handshake or verification raises `TlsError`. `context.reason` names the kind of failure when it is recognised:

- `untrusted_issuer`: the certificate chain does not end in a trusted authority.
- `name_mismatch`: the certificate is not valid for the server name.
- `expired` and `not_yet_valid`: the certificate is outside its validity period.
- `revoked`: the authority revoked the certificate.
- `alpn_mismatch`: the two sides share no application protocol.
- `truncated`: the transport ended without `close_notify`, so the data may be incomplete.
- `transport_ended`: the transport ended during the handshake.
- `stalled`: the TLS session made no progress.
- `native_missing`: the native TLS module is not built.

On macOS and Windows, the operating system's verifier reports many failures as text only. Then `context.reason` is
absent, and the message carries the cause. Test the reason with a fallback, not as an exhaustive list.

## 8. Know the platform differences

- On macOS and Windows, the system verifier may check revocation over the network during the handshake. That call blocks
  the reactor until it completes. Use `system_roots = false` when that is unacceptable.
- macOS refuses a server certificate valid for more than 398 days, even when its authority was added with `ca_pem`. Use
  shorter certificates, or `system_roots = false`.
- An empty or incomplete system store is an error. The handshake raises a `TlsError` that explains the cause and the
  remedy: install the system certificates (the Docker images of Hecate do), or pass `ca_pem`.

## Going further

- [TLS, trust and security](tls-trust-and-security.md): why each check exists, with the six failures printed one by one.
- [Set limits, timeouts and TLS on the HTTP server](../ship-it/http-limits-timeouts-and-tls.md): serve HTTPS with
  `http.Server`, with the same handshake limits.
- [Deadlines and cancellation](../concurrency-and-processes/deadlines-and-cancellation.md): what a cancelled handshake
  leaves behind.
- [Connect and serve over TCP](connect-and-serve-over-tcp.md): the plain worker under this page.
- Reference: [`net.connect_tls`](../../reference/net/tls.md#connect_tls), [`tls.accept`](../../reference/net/tls.md#accept),
  [`tls.server_config`](../../reference/net/tls.md#server_config), [`TlsStream`](../../reference/net/TlsStream.md),
  [`TlsError`](../../reference/net/TlsError.md).
