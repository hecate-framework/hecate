-- Two filters of the bookshelf: authentication, which refuses a request
-- before its action runs, and CORS, which answers the preflight request of
-- a browser and marks the responses to an allowed origin.
local schema = require("hecate.schema")
local hecate = require("hecate")
local http = require("hecate.http")

local filters = {}

---@class traffic.Request : hecate.kernel.Request
---@field principal string?  the user the authentication filter recognised

--- The filter that lets through the requests with a known bearer token and
--- sets `request.principal`; it answers any other with a 401 and the
--- `WWW-Authenticate` field that RFC 9110 asks for.
---@param tokens table<string, string>  bearer token to user name
---@return hecate.kernel.Filter
function filters.authenticate(tokens)
  return {
    handle = function(_, request, next)
      local token = (request.fields:get("Authorization") or ""):match("^Bearer (%S+)$")
      local user = token and tokens[token]
      if user == nil then
        local refused = http.problem.response(401, "A bearer token is needed.")
        refused.fields:set("WWW-Authenticate", 'Bearer realm="bookshelf"')
        return refused
      end
      request.principal = user
      return next(request)
    end,
  }
end

--- The filter that answers CORS for one origin. It is global, because the
--- preflight `OPTIONS` request of a browser matches no declared route and
--- only the global filters see it.
---@param allowed_origin string  `https://shelf.example`
---@return hecate.kernel.Filter
function filters.cors(allowed_origin)
  return {
    handle = function(_, request, next)
      local origin = request.fields:get("Origin")
      if origin ~= allowed_origin then return next(request) end
      local response
      if request.method == "OPTIONS" and request.fields:get("Access-Control-Request-Method") then
        response = http.Response(204)
        response.fields:set("Access-Control-Allow-Methods", "GET, POST, PUT")
        response.fields:set("Access-Control-Allow-Headers", "Authorization, Content-Type")
        response.fields:set("Access-Control-Max-Age", "600")
      else
        -- A global filter receives a Response: the result is serialised.
        response = next(request)
      end
      response.fields:set("Access-Control-Allow-Origin", origin)
      response.fields:add("Vary", "Origin")
      return response
    end,
  }
end

--- The route module of `GET /me`: who the authentication filter saw.
---@param protect hecate.kernel.Filter
---@return hecate.kernel.RouteModule
function filters.me_routes(protect)
  local routes = hecate.routes("me", { filters = { protect } })
  routes:get("/me", {
    name = "me.show",
    summary = "Shows the authenticated user",
    responses = {
      [200] = schema.object({ user = schema.string() }),
      [401] = hecate.problem.Unauthorized,
    },
    ---@param request traffic.Request
    action = function(request) return { user = request.principal } end,
  })
  return routes
end

return filters
