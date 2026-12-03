-- Serves the bookshelf over a real socket: the booted application is an
-- action, a wrapper adds a cookie, and a shutdown waits for the request in
-- flight. Run it from the project directory: `hecate run tour/serve.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")

reactor.run(function()
  -- `boot` decides everything that can be decided before the first request
  -- and returns the action of the application: a function of a request.
  local application = bookshelf.application({ signals = false })
  local serve = application:boot()

  -- An action wraps another one. This one remembers the last book a client
  -- looked at in a cookie, and answers two paths of its own.
  local function action(request)
    if request.path == "/last" then
      local last = request:cookies().last_book
      return http.Response(200, { content = "last book: " .. tostring(last) })
    elseif request.path == "/slow" then
      reactor.sleep(0.2)
      return http.Response(200, { content = "finished" })
    elseif request.path == "/boom" then
      error(core.Error("the shelf is on fire: /srv/secret/path"))
    end
    local response = serve(request)
    local book = request.path:match("^/books/(%d+)$")
    if book and response.status == 200 then
      response:set_cookie(http.SetCookie({
        name = "last_book", value = book, path = "/", http_only = true, same_site = "Lax",
      }))
    end
    return response
  end

  local server = http.Server(action, {
    port = 0,
    -- The server logs a failure of an action, then calls `on_error`.
    on_error = function(err)
      print("on_error saw: " .. err.message)
      -- Prints: on_error saw: the shelf is on fire: /srv/secret/path
    end,
  })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local base = "http://127.0.0.1:" .. listener:local_address().port
  local client <close> = http.Client()
  local bearer = { Authorization = "Bearer s3cret" }

  local health = client:get(base .. "/health")
  print(health.status, health:read_content())
  -- Prints: 200	{"status":"ok"}

  client:post(base .. "/authors", { name = "Frank Herbert" }, { fields = bearer }):read_content()
  local dune = { title = "Dune", isbn = "9780441172719", author_id = 1 }
  client:post(base .. "/books", dune, { fields = bearer }):read_content()

  -- A cookie goes out in a `Set-Cookie` field and comes back in `Cookie`.
  local shown = client:get(base .. "/books/1")
  print(shown.fields:get("Set-Cookie"))
  -- Prints: last_book=1; Path=/; HttpOnly; SameSite=Lax
  local last = client:get(base .. "/last", { fields = { Cookie = "last_book=1" } })
  print(last:read_content())
  -- Prints: last book: 1

  -- A failure of the action never reaches the client: it gets a generic 500.
  local boom = client:get(base .. "/boom")
  print(boom.status, json.encode(boom:read_json(), { pretty = true, canonical = true }))
  -- Prints: 500	{
  --   "detail": "The server could not process the request.",
  --   "status": 500,
  --   "title": "Internal Server Error",
  --   "type": "about:blank"
  -- }

  -- A graceful shutdown: the request in flight finishes, then the server
  -- returns.
  local slow = reactor.fork(function()
    local other <close> = http.Client()
    local response = other:get(base .. "/slow")
    return { response.status, response.fields:get("Connection"), response:read_content() }
  end)
  reactor.sleep(0.05)
  server:shutdown(5)
  reactor.join(serving)
  local finished = reactor.join(slow)
  print(finished[1], finished[2], finished[3])
  -- Prints: 200	close	finished
  application.container:close()
end)
