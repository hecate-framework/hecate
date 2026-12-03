---
description: What TLS protects and what it does not, how a certificate chain proves who a server is, why hecate trusts the operating system's store by default, and the protections that have no switch.
order: 5
---

# TLS, trust and security

*What does TLS protect, how does a client decide to trust a server, and what can I never turn off?*

When your program connects to `library.example` over the internet, three things can go wrong: someone listens to the
bytes, someone changes them, or someone answers *pretending to be* `library.example`. TLS answers all three. This page
explains how, in plain words, and then the choices Hecate makes for you (ADR 0024, accepted 2026-10-18). To use it, read
[TLS client and server](tls-client-and-server.md).

## 1. What TLS protects, and what it does not

**TLS** (Transport Layer Security, [RFC 8446](https://www.rfc-editor.org/rfc/rfc8446) for version 1.3) wraps a TCP
stream in a layer that makes three promises:

- **Confidentiality.** What you send is encrypted: a machine on the path sees noise.
- **Integrity.** A byte changed on the way is detected, and the connection fails instead of delivering it.
- **Authentication.** The client knows it talks to the holder of a *certificate* valid for the name it asked for. (The
  server may ask the client for a certificate too: that is mutual TLS.)

What TLS does not protect matters as much. The machine on the path still sees the address you connect to, the name you
ask for (in the first message, unless extra mechanisms hide it), and the size and timing of what you exchange. And once
the bytes are decrypted at the server, TLS says nothing about what the server does with them. A TLS stream is not a
safe server; it is a safe *pipe* to a server you chose to trust.

In Hecate a TLS session is a `TlsStream`, a [stream](../../reference/glossary.md#concurrency) over another stream that
it owns. Everything on [the transport model](transport-model.md) applies to it.

## 2. The handshake

Before any byte of your conversation moves, the two sides run a **handshake**: they agree on keys and the server proves
who it is.

```mermaid
sequenceDiagram
    participant C as client
    participant S as server
    C->>S: ClientHello (server name, protocols, key share)
    S->>C: ServerHello (key share)
    S->>C: certificate chain and a proof of the key
    Note over C: verify the chain, the name, the dates
    C->>S: finished
    S->>C: finished
    C->>S: encrypted bytes (your protocol)
    S->>C: encrypted bytes
    C->>S: close_notify
    S->>C: close_notify
```

Notice what the client sends first: the **server name** (SNI, [RFC 6066](https://www.rfc-editor.org/rfc/rfc6066)), so
that a machine that serves many names knows which certificate to show, and the list of **application protocols** it
speaks (ALPN, [RFC 7301](https://www.rfc-editor.org/rfc/rfc7301)), so that both agree on what comes next (`http/1.1`, or
your own `shelf-line`). The only step that asks for trust is the third: the client must decide whether the certificate
is good. That decision is the subject of this page.

## 3. How a client decides: certificates and chains

A **certificate** is a signed statement: "this public key belongs to these names, between these dates". The signer is a
**certificate authority** (CA). The server holds the matching private key, so only it can prove it owns the certificate.

Who vouches for the CA? Another CA above it, up to a **root** that the client already trusts. The list of roots a client
trusts is its **trust store**.

```mermaid
flowchart TD
    R["root authority<br/>in the trust store"] -->|"signs"| I["intermediate authority"]
    I -->|"signs"| L["server certificate<br/>names, dates, public key"]
    L -->|"the server sends this chain"| C["client verifies each link"]
```

The client accepts a server only if every one of these holds:

- **The chain.** Each certificate is signed by the next, and the last is a root of the trust store.
- **The name.** The certificate is valid for the name you connected to, or for `server_name` ([RFC
  6125](https://www.rfc-editor.org/rfc/rfc6125)). Without this check, any valid certificate for any site would do.
- **The dates.** The certificate is inside its validity period.
- **Revocation**, when the platform checks it (section 7).

The script below connects to local servers five ways and prints what the client read each time. It uses throwaway
certificates of the tests of `hecate.net`, from a private authority:

<!-- example: examples/bookshelf-network/tour/tls_refusals.lua -->
```lua
-- What a client reads when it cannot trust a server, and what it cannot
-- switch off. Repository only: it needs the native TLS module
-- (`lua tools/run.lua build-native net`) and the throwaway certificates of
-- `packages/net/tests/fixtures`: run it from a checkout of the repository.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local tls = require("shelfnet.tls")

--- The reason of the error a client reads, or `nil` when it connected.
local function refusal(port, options)
  options.family, options.system_roots = "inet", false
  local ok, err = pcall(net.connect_tls, "localhost", port, options)
  if ok then
    err:shutdown() -- close_notify, so that the worker sees a clean end
    err:close()
    return nil
  end
  assert(core.is_instance_of(err, net.TlsError))
  ---@cast err any
  return err.context.reason
end

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local port = listener:local_address().port
  local serving = reactor.fork(tls.serve, listener, {}, "server.pem", "server.key")

  -- Each way a client can refuse a server names its reason.
  print(refusal(port, { ca_pem = tls.fixture("other_ca.pem") }))
  -- Prints: untrusted_issuer
  print(refusal(port, { ca_pem = tls.fixture("ca.pem"), server_name = "library.example" }))
  -- Prints: name_mismatch
  print(refusal(port, { ca_pem = tls.fixture("ca.pem"), alpn = { "other" } }))
  -- Prints: alpn_mismatch
  print(refusal(port, { ca_pem = tls.fixture("ca.pem") }))
  -- Prints: nil

  -- A certificate outside its validity period.
  local old <close> = net.listen("127.0.0.1", 0)
  local serving_old = reactor.fork(tls.serve, old, {}, "expired.pem", "expired.key")
  print(refusal(old:local_address().port, { ca_pem = tls.fixture("expired_ca.pem") }))
  -- Prints: expired

  -- A server that hangs up without `close_notify` cannot tell the client that
  -- the answer is complete: the end of the stream is an error, not an end.
  local rude <close> = net.listen("127.0.0.1", 0)
  local config = net.tls.server_config({
    cert_pem = tls.fixture("server.pem"), key_pem = tls.fixture("server.key"),
  })
  reactor.fork(function()
    local peer = net.tls.accept(rude:accept(), config)
    peer:write("OK Dune\n")
    peer:close() -- no `shutdown` first: no close_notify
  end)
  local victim <close> = net.connect_tls("localhost", rude:local_address().port, {
    family = "inet", ca_pem = tls.fixture("ca.pem"), system_roots = false,
  })
  local reader = victim:reader()
  print(reader:read_line())
  -- Prints: OK Dune
  local complete, truncated = pcall(reader.read_line, reader)
  ---@cast truncated any
  print(complete, truncated.context.reason)
  -- Prints: false	truncated

  -- There is no option that skips the verification, and a mistyped one is an
  -- error, not a silent no-op.
  local accepted, err = pcall(net.tls.client_config, { verify = false })
  print(accepted, core.name(err))
  -- Prints: false	ArgumentError

  serving_old:cancel()
  serving:cancel()
end)
```

Read the prints in order. `untrusted_issuer`: the client trusted another authority, so the chain did not end at a root
it knew. `name_mismatch`: the certificate is for `localhost`, the client asked for `library.example`.
`alpn_mismatch`: no application protocol in common. `nil`: the right authority, name and protocol; it connected. `expired`:
the dates. Then something that no check catches by itself: a server that closed without the final `close_notify` leaves
the client unable to tell a complete answer from a cut one, so the end of the stream raises `TlsError` with the reason
`truncated` instead of returning `nil`. That is why `stream:shutdown()` exists on TLS streams, and why a client ends a
conversation with it. The last print is the subject of section 5.

## 4. What a client trusts by default

By default Hecate lets the operating system decide. `net.connect_tls` and `net.tls.client_config` verify the server
certificate with the verifier of the operating system. On Windows and macOS, the operating system's own services check
the chain. On Linux, the usual certificate directories are read. With no option, a public server works. The Rust crate
that provides this is `rustls-platform-verifier`, used with the `ring` cryptography provider; it adds four to seven
small crates per platform to the native module.

Two other designs were considered and rejected.

- **Trust only what the caller passes in `ca_pem`.** It adds nothing to the dependencies. But nothing works against a
  public server until you ship a bundle of authorities, and stores differ per platform. TLS should work out of the box.
- **Bundle a list of roots in hecate.** The list is the same everywhere. But it goes stale with each release, and it
  ignores what the administrator of the machine decided to trust or to distrust.

The operating system's store follows the machine's own policy, and an administrator can change it without a new release
of Hecate.

### What `ca_pem` adds

`ca_pem` **adds** trust anchors to the system store. It is for a private authority: a company root, or the authority of
a test environment. The system roots stay trusted. `system_roots = false` removes the system roots and trusts only
`ca_pem`, which it then needs. You get a closed trust set, and a verifier that is the same on every platform, with none
of the operating system's policy. The tests of Hecate use it to stay hermetic, and so do the scripts of this part.

The wider the trust set, the more authorities can vouch for any name. If you connect only to services you run, prefer
`system_roots = false` with your own authority: it restores the narrow set.

### An empty store is an error

If the system store is empty or incomplete, a handshake fails with an unknown issuer and raises `TlsError`. There is no
silent fallback to anything else. When the handshake fails with the reason `untrusted_issuer` and the system store was
trusted, the message of the error gives the remedy: install the system certificates, or pass `ca_pem`. The Docker
images of Hecate install them (`ca-certificates`), so that the default works in a container.

## 5. What cannot be disabled

Some protections have no switch at all. An option that would turn verification off does not exist, and passing one is
an error: the last print of the script, `ArgumentError`, is `net.tls.client_config({ verify = false })`. The protections
that stay on are these:

- **Verification itself.** No option installs a verifier that accepts every certificate. The only custom verifier is the
  platform one, and `ca_pem` only adds anchors. Options such as `verify` or `insecure` do not exist: passing them
  raises `ArgumentError`. So does passing a server option to a client configuration.
- **The server name check.** The certificate must be valid for the name you connect to, or for `server_name`. This is
  checked on all three platforms.
- **The protocol floor.** Hecate uses the defaults of rustls: TLS 1.3 and 1.2. There is no option to enable older
  versions or other cipher suites.
- **0-RTT.** It is off. (0-RTT lets a client send data in its very first message, at the price of replay attacks.)

You can still make a connection insecure in your own code: connect to the wrong host, or trust a private authority too
widely. The library removes the switch, not the responsibility.

## 6. Mutual TLS

A server may require the client to prove who it is as well. On the server, `client_ca_pem` names the authority that
signed the client certificates; a client without a valid one fails the handshake. This replaces a password with a
certificate that the client's key proves. [TLS client and server](tls-client-and-server.md) builds one.

## 7. Revocation: taking back a certificate

A certificate is valid until its end date, but a key can leak earlier. **Revocation** is the way an authority says "do
not trust this one any more", through **OCSP** (the Online Certificate Status Protocol, [RFC
6960](https://www.rfc-editor.org/rfc/rfc6960)) or through lists, **CRLs**. Whether a revoked certificate is refused
depends on the platform.

- **Windows and macOS:** the operating system checks revocation, and may fetch the status over the network during the
  handshake.
- **Linux:** no revocation checking at all.
- **`system_roots = false`:** no operating system policy and no input or output. There is no revocation checking on any
  platform.

The fetch on Windows and macOS has a cost. A Hecate process runs one [reactor](../../reference/glossary.md#concurrency),
the event loop that schedules all its [coroutines](../../reference/glossary.md#concurrency). That network call **blocks
the reactor**, and with it every coroutine of the process, until the responder answers or the system gives up. The
addresses come from the certificate authority, not from the server you contact, so a server cannot aim the delay at an
address of its own; a slow authority can still delay a handshake. If a handshake must never block, use
`system_roots = false` and accept that revocation is not checked.

On the server side, a server that asks for client certificates (`client_ca_pem`) checks them for revocation only when
you give it lists in `client_crl_pem`.

## 8. A platform rule: 398 days on macOS

macOS refuses a server certificate valid for more than 398 days. It does so even when the certificate authority was
added with `ca_pem`, because the operating system's policy applies. Long-lived certificates from a private authority
therefore fail on macOS with the default trust. Short-lived certificates, or `system_roots = false`, avoid it. The error
is the system's own text: it reports "not standards compliant", and `context.reason` may be absent.

## 9. What is not provided yet

- session resumption settings;
- OCSP stapling policy;
- refreshing or fetching certificate revocation lists;
- selecting a certificate by SNI on the server;
- certificate details beyond the DER bytes of the peer certificate;
- Android (the platform verifier needs a Java runtime there).

## Going further

- [TLS client and server](tls-client-and-server.md): the next question: write the client and the server, with ALPN and
  client certificates.
- [The transport model](transport-model.md): the stream rules that a `TlsStream` keeps, and why `close` cannot send
  `close_notify`.
- [The HTTP model](http-model.md): HTTPS is HTTP over the stream you just secured.
- [Set limits, timeouts and TLS on the HTTP server](../ship-it/http-limits-timeouts-and-tls.md): the TLS options of
  `http.Server` for a deployment.
- Reference: [`hecate.net.tls`](../../reference/net/tls.md), [`TlsError`](../../reference/net/TlsError.md).
