---
description: Bound what one client can make your server hold with limits and timeouts, read every default, and serve HTTPS - what a certificate is, why a client trusts it, and how to give the bookshelf one.
order: 1
---

# Set limits, timeouts and TLS on the HTTP server

*My server is about to meet the internet. How do I stop one bad client from hurting the others, and how do I serve
HTTPS?*

On your machine, every client is you. On the internet, a client can be slow, huge, silent or hostile, and your server
has to serve all of them with the same memory and the same file descriptors. This page does two jobs. First it
explains the **limits and timeouts** of the HTTP server, each one with the trouble it prevents, and sets them for the
bookshelf. Then it explains **TLS**, the protocol behind HTTPS, from scratch, and gives the bookshelf a certificate.
The code is the project `examples/bookshelf-shipped`, which continues the one of
[Validate input with schemas](../make-it-serious/validate-with-schemas.md).

## 1. Why a server needs limits

A server holds something for every client: a connection (a file descriptor, which the operating system hands out in
limited number), a buffer for the request it is reading, and a coroutine that serves it. If a client can make the server
hold these for as long as it likes, a few clients are enough to use them all up. The server then refuses honest clients
too.

Three kinds of client cause it, by bad luck or on purpose:

- The **big** client sends more than you expected: a head with a thousand header fields, or a body of several gigabytes.
- The **slow** client sends a request one byte at a time, or sends half of it and goes quiet. The server waits for the
  rest, and the connection stays taken. The best known form is called *slowloris*.
- The **absent** client stops reading the response, or leaves a connection open and never sends another request.

The defence is the same each time: put a bound on every stage of the exchange, so that no stage can last or grow
without end. A **limit** bounds a size or a count. A **[timeout](../../reference/glossary.md#concurrency)** bounds a
duration in seconds.

```mermaid
flowchart TD
    A["connection accepted"] --> B["head<br/>sizes, head_timeout"]
    B --> C["content<br/>max_content, content_timeout,<br/>request_timeout"]
    C --> D["your action<br/>(no limit, see section 4)"]
    D --> E["response<br/>write_timeout"]
    E --> F["wait for the next request<br/>idle_timeout"]
    F --> B
```

The picture follows one connection. A [head](../../reference/glossary.md#http) is the first part of a request: the start
line and the header fields, up to the empty line. The content is the body. Each stage has its own bound, because each
stage is attacked differently. Every option has a default, so a server is never unbounded by accident.

> [!NOTE] See more: why these defaults
> [The HTTP model](../down-to-the-network/http-model.md#why-these-defaults) gives the reason of each value and what
> common servers choose. This page is the list to set them from.

## 2. What each limit protects against

Read this part once, before the list of options. Each paragraph names a stage, the trouble, and the bounds.

**The head.** A client could send a head of any size. The parser refuses a request target of more than 8192 bytes
(answer `414`), a field name or value of more than 8192 bytes, more than 100 fields, or a head of more than 65536 bytes
in all (answer `431`). And it gives the head a deadline: `head_timeout`, 60 seconds from the first byte of the head to
its end. The deadline covers the whole head, so a client that sends a byte every few seconds does not extend it. That is
what stops a slowloris. A head is small, so a time budget for all of it is fair.

**The content.** `max_content` is the largest body the server accepts: 1 MiB by default (answer `413`). It is small on
purpose, so that no route accepts uploads by accident. A route that needs more asks for more. A body can be large and
slow for good reasons, so two timeouts treat it more gently than a head. `content_timeout` (60 seconds) is the longest
the server waits between two reads: a slow but steady upload is not cut. `request_timeout` (300 seconds) is the cap on
the whole exchange, from the end of the head to the last byte of the body, so that a client that sends one byte per
minute still ends. Both answer `408`.

**The wait between requests.** A connection can be reused for several requests (a
[persistent connection](../../reference/glossary.md#http)). `idle_timeout` (75 seconds) closes one that stays quiet,
without an answer. Idle connections hold descriptors for nothing.

**The response.** A client that stops reading makes the server's write wait forever. `write_timeout` (60 seconds)
closes the connection. `drain_timeout` (5 seconds) covers a related case: when an action did not read all the body,
the server reads the rest to reuse the connection, and gives up after this time.

**The number of connections.** `max_connections` has no default. Without it, the limit is the descriptor limit of the
process, and `idle_timeout` and `head_timeout` free the descriptors of silent clients. Set it on a server that faces
the internet: about 80 percent of the descriptor limit (50000 with `ulimit -n 65536`, or 800 with the usual 1024).
Raise the descriptor limit too (`ulimit -n`, or `LimitNOFILE` in a systemd unit). A connection over the limit waits in
the backlog, the queue of connections that the kernel accepted and the server has not taken yet. `backlog` (128) is its
size; when it is full, further clients wait and then time out. There is no `503`.

**The TLS handshake.** Section 5 explains the handshake. Here it is enough to know that a client that starts one and
stalls holds a slot. `handshake_timeout` (10 seconds), `max_handshakes` (64 at once) and `max_handshake_bytes` (65536
bytes read from a client before the handshake ends) bound it.

### The options, in one list

All the options are options of `hecate.http.Server`, given to an `Application` as its `server` option. The parser limits
go in a `parser` table. With the default and what the client gets when the bound is crossed:

- `parser.max_target_size`: 8192 bytes, `414`.
- `parser.max_field_size`: 8192 bytes, `431`.
- `parser.max_fields`: 100, `431`.
- `parser.max_head_size`: 65536 bytes, `431`.
- `max_content`: 1048576 bytes, `413`.
- `head_timeout`: 60 s, `408`.
- `content_timeout`: 60 s, `408`.
- `request_timeout`: 300 s, `408`.
- `idle_timeout`: 75 s, the connection closes without an answer.
- `write_timeout`: 60 s, the connection closes.
- `drain_timeout`: 5 s, the connection closes.
- `max_connections`: none, the excess waits in the backlog.
- `backlog`: 128, the kernel refuses.
- `handshake_timeout`: 10 s, `max_handshakes`: 64, `max_handshake_bytes`: 65536, only with `tls`.

A bound that is crossed is answered with [problem details](../../reference/glossary.md#http) when there is something to
answer, then the connection closes. An unknown option, or a value out of range, raises an `ArgumentError` when the server
is created, so a typo stops the boot. `http.Server.DEFAULTS` holds the values the server applies.

Two details of the timeouts. Behind a reverse proxy, give the proxy an upstream keep-alive timeout shorter than
`idle_timeout`, so that the proxy is the one that closes an idle connection and never reuses one that the server just
closed. And [pipelining](../../reference/glossary.md#http), several requests sent without waiting for the answers,
needs no option: the server reads at most 16 KiB at a time, and only after it has answered every request already parsed.

## 3. Set the limits of the bookshelf

Limits are the business of the deployment: a laptop and a server do not want the same numbers. So the bookshelf does not
write them in code. It declares an `http` section in its configuration, and one small module turns the section into the
options of the server. This is `src/bookshelf/serving.lua`:

<!-- example: examples/bookshelf-shipped/src/bookshelf/serving.lua -->
```lua
-- How the application listens: the keys of the `http` section of the
-- configuration, and the options of the HTTP server that they become.
local schema = require("hecate.schema")

local serving = {}

-- The keys that the deployment sets, with the values of development. The
-- limit on the content is tighter than the default of the server (1 MiB): a
-- book is a few hundred bytes.
serving.properties = {
  http = schema.default(schema.object({
    host = schema.default(schema.string(), "127.0.0.1"),
    port = schema.default(schema.integer({ minimum = 0, maximum = 65535 }), 8080),
    max_content = schema.default(schema.integer({ minimum = 1 }), 65536),
    max_connections = schema.optional(schema.integer({ minimum = 1 })),
    head_timeout = schema.default(schema.number({ exclusive_minimum = 0 }), 10),
    idle_timeout = schema.default(schema.number({ exclusive_minimum = 0 }), 60),
    -- Paths of two files; when present, the server speaks HTTPS.
    tls = schema.optional(schema.object({
      certificate_file = schema.string(),
      key_file = schema.string(),
    })),
  }), {}),
}

--- Reads a whole file, or raises an error that names it.
---@param path string
---@return string
local function read_file(path)
  local file, message = io.open(path, "rb")
  if file == nil then error("cannot read " .. tostring(message), 0) end
  local text = file:read("a")
  file:close()
  return text
end

--- The options of `hecate.http.Server` for a configuration.
---@param configuration hecate.config.Configuration
---@return hecate.http.ServerOptions
function serving.server_options(configuration)
  local http = configuration:get("http")
  local options = {
    host = http.host,
    port = http.port,
    max_content = http.max_content,
    max_connections = http.max_connections,
    head_timeout = http.head_timeout,
    idle_timeout = http.idle_timeout,
  }
  if http.tls ~= nil then
    options.tls = {
      cert_pem = read_file(http.tls.certificate_file),
      key_pem = read_file(http.tls.key_file),
    }
  end
  return options
end

return serving
```

The module does two things. `serving.properties` declares the keys, with a schema each and a default for the
development machine. `serving.server_options` reads the [configuration](../../reference/glossary.md#configuration) and
returns the options. The bookshelf accepts a body of 64 KiB at most, where the server's default is 1 MiB: a book is a few
hundred bytes, and a smaller bound costs nothing. The `main.lua` of the project passes the options to the `Application`:

<!-- example: examples/bookshelf-shipped/main.lua -->
```lua
-- Starts the application: `hecate serve`, or `lua main.lua` from this
-- directory. Where it listens, its limits and its TLS files come from the
-- `http` section of the configuration (`HECATE_HTTP__PORT`, ...); the
-- number of worker processes from `server.workers`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local reactor = require("hecate.reactor")
local config = require("hecate.config")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

local configuration = config.load({ properties = serving.properties })
local app = bookshelf.application({
  configuration = configuration,
  server = serving.server_options(configuration),
})
reactor.run(function() app:serve() end)
```

A deployment sets a key from a file of `config/` or from a variable of the environment. The name of the variable is
`HECATE_`, then the path of the key in upper case with two underscores between the parts: `http.max_content` is
`HECATE_HTTP__MAX_CONTENT`, and `http.tls.key_file` is `HECATE_HTTP__TLS__KEY_FILE`. A wrong value, such as a port of
70000, stops the boot with a message that names the key.

> [!NOTE] See more: the layers of the configuration
> [Configure an application](../make-it-serious/configure-an-application.md) explains the layers (defaults, files,
> variables, secret files), how a secret stays out of the logs, and how to read a key.

The script `tour/limits.lua` shows the limits at work. It sets three keys the way a deployment would, with variables,
starts the application on a real port, and sends it three requests. Run it from the project directory with
`hecate run tour/limits.lua`.

<!-- example: examples/bookshelf-shipped/tour/limits.lua -->
```lua
-- What the limits of the server do. The application listens on a real
-- port here, with the limits of the configuration below. Run it from the
-- project directory: `hecate run tour/limits.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local http = require("hecate.http")
local json = require("hecate.json")
local net = require("hecate.net")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- The `http` section, set the way a deployment sets it: by variables of the
-- environment. Port 0 lets the system choose a free port, and one worker
-- keeps the application in this process.
local variables = {
  HECATE_SERVER__WORKERS = "1",
  HECATE_HTTP__PORT = "0",
  HECATE_HTTP__MAX_CONTENT = "120",
  HECATE_HTTP__HEAD_TIMEOUT = "1",
}
local configuration = config.load({
  properties = serving.properties,
  getenv = function(name) return variables[name] end,
  -- No file of `config/`: the script does not depend on where it runs.
  read_file = function() return nil, "no such file", true end,
})
print(configuration:get("http.max_content"), configuration:get("http.head_timeout"))
-- Prints: 120	1

reactor.run(function()
  local app = bookshelf.application({
    configuration = configuration,
    server = serving.server_options(configuration),
    signals = false,
  })
  local running = reactor.fork(app.serve, app)
  while app:local_address() == nil do reactor.sleep(0.01) end
  local base = "http://127.0.0.1:" .. app:local_address().port
  local client <close> = http.Client()

  -- A body within the limit is served as usual.
  local added = client:post(base .. "/authors", { name = "Frank Herbert" })
  print(added.status, pretty(added:read_json()))
  -- Prints: 201	{
  --   "id": 1,
  --   "name": "Frank Herbert"
  -- }

  -- A body over 120 bytes is refused before the action runs.
  local too_big = client:post(base .. "/authors", { name = ("x"):rep(200) })
  print(too_big.status, too_big.fields:get("Content-Type"))
  -- Prints: 413	application/problem+json
  print(pretty(too_big:read_json()))
  -- Prints: {
  --   "detail": "The request content exceeds the limit of the server.",
  --   "status": 413,
  --   "title": "Content Too Large",
  --   "type": "about:blank"
  -- }

  -- A client that starts a request head and stops: after `head_timeout`
  -- (1 second here) the server answers 408 and closes the connection.
  local slow <close> = net.connect("127.0.0.1", app:local_address().port)
  slow:write("GET /books HTTP/1.1\r\nHost: bookshelf\r\n")
  local answer = assert(slow:read())
  print((answer:match("^[^\r\n]*")))
  -- Prints: HTTP/1.1 408 Request Timeout

  app:shutdown()
  reactor.join(running)
end)
```

The first request is a normal author, and the answer is the author with its id: nothing changed for a client that
behaves. Notice the second answer. The body of 200 bytes crossed the limit of 120, so the server answered `413` as
[problem details](../../reference/glossary.md#http) and the action never ran: no author was added, and the `422` of the
schema was not even needed. The limit of the server is the first wall, the schema the second. The third request is a
slowloris in two lines: the head starts and never ends, and a second later the server answers `408 Request Timeout` and
closes the connection, instead of waiting for ever.

## 4. Bound the action yourself

The server bounds the exchange, not your code. It has no timeout for an action: an action that never returns holds its
connection. Bound the slow calls inside the action, with `reactor.deadline`:

```lua
action = function(request)
  return reactor.deadline(5, function()
    return catalogue.find_book(shelf, request.parameters.path.id)
  end)
end
```

When the deadline expires, `reactor.deadline` raises `DeadlineExceededError`, and the application answers a generic `500`.
Catch the error yourself to answer a `503` instead.

> [!NOTE] See more: deadlines and cancellation
> A [deadline](../../reference/glossary.md#concurrency) is an absolute bound on a computation, a timeout a relative
> one. [Deadlines and cancellation](../concurrency-and-processes/deadlines-and-cancellation.md) shows how they nest and
> how a cancelled computation cleans up.

## 5. TLS from scratch

Everything above protects the server. TLS protects the conversation.

### The problem

An HTTP request crosses the network in clear text, through machines that you do not control: the wifi of a café, the
routers of a provider. Anyone on the path can do three things. They can **read** it (a password, a session token). They
can **change** it (a different amount in a payment). And they can **pretend to be the server**, so that the client talks
to an impostor. HTTPS is HTTP carried inside TLS (Transport Layer Security), a layer that gives the client three
guarantees: **confidentiality** (nobody on the path can read the exchange), **integrity** (nobody can change it without
the receiver noticing) and **authentication** (the client knows it is talking to the real server).

### The ideas in four words

TLS rests on a few ideas, and you can use it without the mathematics.

- A **key pair** is two numbers that go together: a *public key*, which you give to everyone, and a *private key*, which
  you keep secret. What the public key encrypts only the private key opens. What the private key signs, anyone can check
  with the public key.
- A **certificate** is a small document that says "this public key belongs to the name `books.example.com`". It also
  says from when to when it is valid. It is a statement, so anyone could write one. What makes it worth something is the
  next item.
- A **certificate authority** (CA) is an organisation that signs certificates, after checking that the requester controls
  the name. Let's Encrypt is a free one. A signature is a proof: it says "I, the authority, certify this".
- A **trust store** is the list of authorities that a client believes in: the operating system ships one, with about a
  hundred of them. The client trusts a certificate when an authority of its store signed it, directly or through a
  chain of intermediate authorities.

Why this works: the server proves it holds the private key that goes with the certificate. The certificate ties that key
to the name. The authority, whom the client trusts, vouches for the tie. An impostor cannot get such a certificate for a
name it does not control.

### The handshake

Before the first HTTP byte, the client and the server run a **handshake**. It happens once per connection.

```mermaid
sequenceDiagram
    participant C as client
    participant S as server
    C->>S: hello, the name I want (books.example.com)
    S->>C: certificate chain, and a proof of the private key
    Note over C: is the chain signed by an authority I trust?<br/>is the name right? is it still valid?
    C->>S: the secret for this connection, sealed for the server
    Note over C,S: both derive the same session keys
    C->>S: HTTP request, encrypted
    S->>C: HTTP response, encrypted
```

The client checks three things: the chain ends at an authority in its trust store, the certificate is for the name it
asked for, and today is inside the dates of validity. If one fails, the client stops before sending anything. Then
client and server agree on fresh keys that only they know, and the HTTP exchange goes on encrypted under them.

### What the server needs

Two things, and one of them is a secret.

- The **certificate chain**: your certificate, then the intermediate certificates that lead to the authority, in a PEM
  file (a text format that begins with `-----BEGIN CERTIFICATE-----`). The authority gives it to you.
- The **private key**, in a PEM file too. **Keep it secret.** Whoever holds it can pretend to be your server. Give the file
  to the process only: mode `0600`, mounted as a secret by your platform, never in the repository, never in an image.

### A certificate for local work

For a test you can be your own authority. This command makes a certificate and a key for `localhost`, valid for 30 days:

```sh
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 \
  -keyout server.key -out server.pem -subj "/CN=localhost" \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1"
```

A certificate that signs itself is trusted by nobody, so a client has to be told to trust it:
`curl --cacert server.pem https://localhost:8443/`. For a real server, get a certificate from a public authority. Let's
Encrypt issues them for free, and tools such as `certbot` or the reverse proxy Caddy obtain and renew them for you. A
certificate lives for months, not years: plan its renewal.

### Serve HTTPS from the bookshelf

With the two files in hand, give their paths to the `tls` keys of the `http` section. The server then speaks HTTPS on its
port, and only HTTPS. The script `tour/tls.lua` does it with the throwaway keys of the tests of `hecate.net`, and calls
the application with two clients. TLS needs the native TLS module of `hecate.net`; when it is missing, the error names
the command that builds it.

<!-- example: examples/bookshelf-shipped/tour/tls.lua -->
```lua
-- The application over HTTPS. The certificate and the key are the throwaway
-- files of the tests of `hecate.net` (use your own, see the guide). Run it
-- from the project directory: `hecate run tour/tls.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local core = require("hecate.core")
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]") or "."
local fixtures = here .. "/../../../packages/net/tests/fixtures/"

--- Reads a whole file.
local function read(path)
  local file = assert(io.open(path, "rb"))
  local text = file:read("a")
  file:close()
  return text
end

-- The two files are named by the configuration, as a deployment names them.
local variables = {
  HECATE_SERVER__WORKERS = "1",
  HECATE_HTTP__PORT = "0",
  HECATE_HTTP__TLS__CERTIFICATE_FILE = fixtures .. "server.pem",
  HECATE_HTTP__TLS__KEY_FILE = fixtures .. "server.key",
}
local configuration = config.load({
  properties = serving.properties,
  getenv = function(name) return variables[name] end,
  -- No file of `config/`: the script does not depend on where it runs.
  read_file = function() return nil, "no such file", true end,
})

reactor.run(function()
  local app = bookshelf.application({
    configuration = configuration,
    server = serving.server_options(configuration),
    signals = false,
  })
  local running = reactor.fork(app.serve, app)
  while app:local_address() == nil do reactor.sleep(0.01) end
  local url = "https://localhost:" .. app:local_address().port .. "/health"

  -- A client that trusts the authority that signed the certificate.
  local trusting <close> = http.Client({
    tls = { ca_pem = read(fixtures .. "ca.pem"), system_roots = false },
  })
  local health = trusting:get(url)
  print(health.status, json.encode(health:read_json()))
  -- Prints: 200	{"status":"ok"}

  -- A client that knows only the authorities of the operating system
  -- refuses the connection: nobody it trusts vouches for this certificate.
  local strict <close> = http.Client()
  local refused, failure = pcall(strict.get, strict, url)
  print(refused, core.name(failure))
  -- Prints: false	TlsError

  app:shutdown()
  reactor.join(running)
end)
```

The first client trusts the authority that signed the test certificate (`ca_pem`), and the answer is the health check,
read over an encrypted connection. Notice the second client. It trusts only the authorities of the operating system, and
nobody in that list vouches for a throwaway certificate, so it refuses the connection before sending a request: a
`TlsError`. On Linux its `reason` is `untrusted_issuer`; the verifier of another platform words the refusal differently, so
the script prints only what holds everywhere. That refusal is the whole point of TLS. There is no option to skip the
check, on purpose: a client that accepts any certificate protects nothing.

A failed handshake sends the client nothing. The server logs `http.Server: TLS handshake failed`, with the address of the
peer and the class of the reason, and nothing else leaves it. Each connection runs its handshake in its own computation,
never in the loop that accepts, so a silent client holds only its own slot.

### Terminate TLS in the application, or in front of it

Two designs work, and you can choose by what you already run.

- **In the application**, as above. Nothing else to deploy, and the traffic is encrypted all the way. You manage the
  certificate files and their renewal, and you restart or reload the application to load a renewed certificate.
- **In a reverse proxy** (Caddy, nginx, the load balancer of your cloud), which owns the public port and the
  certificates and speaks plain HTTP to the application over the loopback or a private network. The proxy renews
  certificates by itself, and the application stays simple. [Deliver to a server](deliver-to-a-server.md) and the
  Docker Compose pages use this design.

### The client side

`http.Client` trusts the authorities of the operating system, and the check cannot be turned off. Its `tls` option
*adds* to that trust. `ca_pem` adds an authority, for a private one such as the CA of a company. `system_roots = false`
trusts `ca_pem` only. `cert_pem` and `key_pem` present a client certificate, for services that must authenticate their
callers (*mutual TLS*). The `connect_timeout` of the client covers the handshake too.

> [!NOTE] See more: trust, client certificates and ALPN
> [TLS trust and security defaults](../down-to-the-network/tls-trust-and-security.md) explains why hecate delegates to
> the operating system's verifier and what the platforms differ on. [TLS client and server](../down-to-the-network/tls-client-and-server.md)
> shows the lower-level calls, client certificates on the server, and the choice of the application protocol (ALPN).

## Going further

- [Deliver to a server](deliver-to-a-server.md): the next question. The limits and the certificate are ready: how does
  the application get onto a Linux server and stay running?
- [Run an application with Docker Compose](run-with-docker-compose.md): the same, in a container.
- [Multi-process serving](multi-process-serving.md): every worker builds its server from the same options. Why one
  process is not enough, and how several share a port.
- [The HTTP model](../down-to-the-network/http-model.md): why every limit exists, and what the parser refuses by
  design.
- [Use the HTTP client](../handle-real-traffic/use-the-http-client.md): the other side of these timeouts, and its trust
  options.
- [Before going to production](../make-it-serious/before-going-to-production.md): the checklist that lists these
  settings among the others.
