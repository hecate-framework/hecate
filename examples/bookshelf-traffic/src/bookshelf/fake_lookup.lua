-- A stand-in for the ISBN lookup service, for the tours and the tests: a
-- small HTTP server on a free port whose answer depends on the ISBN asked.
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")

local fake = {}

--- ISBNs with a known answer, and what each one makes the fake do.
fake.DUNE = "9780441172719"  -- found
fake.EMMA = "9780141439587"  -- moved: a 301 to its new address
fake.LOOP = "9780000000004"  -- a 301 to itself
fake.SLOW = "9780000000001"  -- answers after one second
fake.BROKEN = "9780000000002"  -- answers 500
fake.GARBLED = "9780000000003"  -- answers 200 with text that is not JSON

--- A running fake service.
---@class traffic.FakeLookup
---@field url string  `http://127.0.0.1:<port>`
---@field requests string[]  the request lines it received, in order
---@field stop fun()  shuts it down

local function answer(value)
  return http.Response(200, {
    content = json.encode(value),
    fields = http.Fields({ ["Content-Type"] = "application/json" }),
  })
end

--- Starts the fake; call it inside a reactor.
---@async
---@return traffic.FakeLookup
function fake.start()
  local requests = {}
  local function action(request)
    requests[#requests + 1] = request.method .. " " .. request.path
    local isbn = request.path:match("^/isbn/(%d+)$")
    local moved = request.path:match("^/catalogue/(%d+)$")
    if moved == fake.EMMA then
      return answer({ pages = 474, publisher = "John Murray", subjects = { "novel of manners" } })
    end
    if isbn == fake.DUNE then
      return answer({ pages = 412, publisher = "Chilton Books", subjects = { "science fiction", "ecology" } })
    elseif isbn == fake.EMMA then
      return http.Response(301, { fields = http.Fields({ Location = "/catalogue/" .. isbn }) })
    elseif isbn == fake.LOOP then
      return http.Response(301, { fields = http.Fields({ Location = "/isbn/" .. isbn }) })
    elseif isbn == fake.SLOW then
      reactor.sleep(1)
      return answer({ pages = 1 })
    elseif isbn == fake.BROKEN then
      return http.problem.response(500)
    elseif isbn == fake.GARBLED then
      return http.Response(200, { content = "<html>maintenance</html>" })
    end
    return http.problem.response(404)
  end
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  return {
    url = "http://127.0.0.1:" .. listener:local_address().port,
    requests = requests,
    stop = function()
      server:shutdown(1)
      reactor.join(serving)
    end,
  }
end

return fake
