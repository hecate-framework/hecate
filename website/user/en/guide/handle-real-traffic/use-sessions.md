---
description: Sign users in with server-side sessions - sign-up, login and logout routes, the session cookie, Cache-Control no-store, the SessionAuthentication filter, cross-origin protection and session stores.
order: 18
---

# Sign users in with sessions

*The user gave the right password once. How does the next request say who it comes from, and how do they sign out?*

A [session](../../reference/glossary.md#security) is state the server keeps for a user between requests. The browser
holds only a cookie with a random token that names it. The server can therefore end a session at once.

Use sessions for a web application that a browser runs. For a program that calls your API with a token from an identity
provider, read [Accept bearer tokens](use-bearer-tokens.md) instead.

```mermaid
sequenceDiagram
    participant B as Browser
    participant A as API
    participant S as Session store
    B->>A: POST /session (name, password)
    A->>A: verify the password
    A->>S: put a new session
    A-->>B: 204, Set-Cookie
    B->>A: GET /me, Cookie
    A->>S: get the session
    A-->>B: 200
    B->>A: DELETE /session, Cookie
    A->>S: delete the session
    A-->>B: 204, cookie removed
```

## Sign up, sign in, sign out

Here is the whole cycle, with accounts kept in a table.
[Password hashing](hash-passwords.md) is the page before this one.

<!-- example: packages/security/examples/hecate.security.Sessions.lua -->
```lua
-- Sign-up, login and logout with server-side sessions behind a cookie.
local core = require("hecate.core")
local hecate = require("hecate")
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local schema = require("hecate.schema")
local security = require("hecate.security")

local hashing = security.PasswordHashing()
local sessions = security.Sessions({ store = security.MemorySessionStore() })
local signed_in = security.SessionAuthentication({ sessions = sessions })

local accounts = {} -- name to hash; a relation of your database

-- `max_length` counts characters: 1024 of them are at most 4096 bytes, the
-- longest password that is hashed.
local Credentials = schema.object({
  name = schema.string({ min_length = 1, max_length = 100 }),
  password = schema.string({ min_length = 12, max_length = 1024 }),
})

-- A response that sets the session cookie and that nothing may cache.
local function with_cookie(cookie)
  local response = http.Response(204)
  response:set_cookie(cookie)
  response.fields:set("Cache-Control", "no-store")
  return response
end

-- No filter here: these routes are for visitors who have no session yet.
local public = hecate.routes("public")

public:post("/accounts", {
  name = "account.create",
  content = { ["application/json"] = Credentials },
  action = function(request)
    local input = request.content
    local stored = hashing:hash(input.password)
    -- Check after hashing: `hash` suspends, and another request may have
    -- taken the name meanwhile.
    if accounts[input.name] then return hecate.problem.Conflict() end
    accounts[input.name] = stored
    return hecate.respond(201)
  end,
})

public:post("/session", {
  name = "session.start",
  content = { ["application/json"] = Credentials },
  action = function(request)
    local input = request.content
    local stored = accounts[input.name]
    if not hashing:verify(input.password, stored) then
      return hecate.problem.Unauthorized({
        fields = { ["WWW-Authenticate"] = "Cookie" },
      })
    end
    if hashing:needs_rehash(stored) then
      local renewed = hashing:hash(input.password)
      -- `hash` suspends: do not write over a password changed meanwhile.
      if accounts[input.name] == stored then accounts[input.name] = renewed end
    end
    local principal = security.Principal({ subject = input.name })
    return with_cookie(sessions:start(request, principal))
  end,
})

public:delete("/session", {
  name = "session.finish",
  action = function(request) return with_cookie(sessions:finish(request)) end,
})

-- Every route of this module needs a live session.
local private = hecate.routes("private", { filters = { signed_in } })

private:get("/me", {
  name = "account.me",
  action = function(request)
    return { name = request.principal.subject }
  end,
})

reactor.run(function()
  local serve = hecate.Application({ routes = { public, private } }):boot()

  local function ask(method, target, fields, content)
    fields = fields or {}
    if content then fields["Content-Type"] = "application/json" end
    return serve(http.Request({
      method = method, target = target, fields = http.Fields(fields),
      content = content and json.encode(content),
    }))
  end

  local ada = { name = "ada", password = "correct horse battery" }
  print(ask("POST", "/accounts", nil, ada).status)
  -- Prints: 201

  local wrong = { name = "ada", password = "not the password" }
  print(ask("POST", "/session", nil, wrong).status)
  -- Prints: 401

  local login = ask("POST", "/session", nil, ada)
  print(login.status, login.fields:get("Cache-Control"))
  -- Prints: 204	no-store
  local set_cookie = login.fields:get_all("Set-Cookie")[1]
  print((set_cookie:gsub("=[^;]+", "=...", 1)))
  -- Prints: __Host-session=...; Path=/; Secure; HttpOnly; SameSite=Lax

  -- A browser sends the name and the value back.
  local cookie = set_cookie:match("^[^;]+")
  print(ask("GET", "/me", { Cookie = cookie }).content)
  -- Prints: {"name":"ada"}
  print(ask("GET", "/me").status)
  -- Prints: 401

  -- A page of another origin cannot log the user out.
  local forged = ask("DELETE", "/session", {
    Cookie = cookie, Origin = "https://evil.example",
    ["Sec-Fetch-Site"] = "cross-site",
  })
  print(forged.status)
  -- Prints: 403

  print(ask("DELETE", "/session", { Cookie = cookie }).status)
  -- Prints: 204
  print(ask("GET", "/me", { Cookie = cookie }).status)
  -- Prints: 401
end)
```

The parts are these.

- `security.Sessions` starts, reads and ends sessions, over a *store* that keeps them.
- `sessions:start(request, principal)` returns the cookie to set. A
  [principal](../../reference/glossary.md#security) is the identity that a request is authenticated as. Call `start` only
  after you have checked the password.
- `sessions:finish(request)` ends the session and returns the cookie that removes it from the browser.
- `security.SessionAuthentication` is a [filter](filters.md), code that runs around an action. It sets
  `request.principal`, and answers `401` without a live session.

Mark the login and logout responses `Cache-Control: no-store`, as the example does. Nothing must keep a copy of a
response that carries a session cookie. The package does not set this field for you.

## Protect routes

Give the filter to the route modules that need a signed-in user. The public routes, sign-up and login among them, stay
in a module without it.

A route that declares its own `filters` list *replaces* the default filters of its module. List the session filter again
there, or the route is no longer protected.

Pass `optional = true` to let a request without session pass as anonymous. `request.principal` is then `nil`.

## The cookie and how long it lasts

The cookie is `__Host-session`, with `Secure`, `HttpOnly` and `SameSite=Lax`. It holds the token and nothing else. A
browser sends a `Secure` cookie over HTTPS only, so [set up TLS](../ship-it/http-limits-timeouts-and-tls.md).

A session ends after 30 minutes without a request, or 12 hours after its start. Change these with `idle_timeout` and
`lifetime`, in seconds. `same_site = "Strict"` and `cookie_name` are options too. Keep the `__Host-` prefix: without it,
a sibling subdomain can plant a cookie.

Starting a session ends the one the request came with. A login never reuses a session.

## Requests from other origins

A browser sends a cookie whoever wrote the page that makes the request. So `start`, `finish` and the filter answer `403`
to a request from another *origin* (scheme, host and port), unless its method is `GET`, `HEAD` or `OPTIONS`. Keep those
three methods free of changes.

The check reads the `Sec-Fetch-Site` and `Origin` fields that browsers send. A request with neither field passes: it does
not come from a browser. No anti-forgery token is needed or issued.

A front end on another origin must be named:

```lua
local sessions = security.Sessions({
  store = security.MemorySessionStore(),
  trusted_origins = { "https://app.example" },
})
```

That front end also needs [CORS](filters.md#answer-cors-with-a-filter), to be allowed to read the answers.

## Several processes need a store of your own

`security.MemorySessionStore` keeps the sessions in one process. They are lost when it stops, and another
[worker](../ship-it/multi-process-serving.md) does not see them. It holds at most 10000 sessions and 10 for one user,
and drops the least recently used one first.

With several processes, write a store over a shared database. It is an object with four methods:

| Method | Does |
|---|---|
| `get(id)` | returns the record, or `nil` |
| `put(id, record)` | stores the record |
| `touch(id, seen_at)` | updates `seen_at` of an existing record; never creates one |
| `delete(id)` | removes the record |

The methods may suspend. The `id` is a SHA-256 of the token, so that reading the store does not give a usable cookie.
Ending every session of one user is not built.

## What is logged

Refusals and session starts are [records](../make-it-serious/log-structured-records.md) of the default logger. Their
codes are `hecate.security.session_started`, `authentication_refused`, `authorisation_refused` and `request_refused`
(the last three under the same `hecate.security.` prefix). They hold no credential. They hold the subject when it is
known: use an opaque identifier as the subject if yours is personal data.

## Going further

- [Authorise requests](authorise-requests.md): being signed in is not the same as being allowed.
- [Accept bearer tokens](use-bearer-tokens.md): authentication for programs.
- The [code reference](../../reference/security/index.md) of `hecate.security`.
