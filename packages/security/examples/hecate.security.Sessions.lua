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
