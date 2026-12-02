-- Asks another service what it knows about an ISBN. The call can fail in
-- five ways, and each one becomes a reason the caller can act on.
local core = require("hecate.core")
local http = require("hecate.http")
local net = require("hecate.net")
local reactor = require("hecate.reactor")

--- What the other service knows about a book.
---@class traffic.Details
---@field pages? integer
---@field publisher? string
---@field subjects? string[]

--- Where the lookup service is, and how long a call may take.
---@class traffic.LookupSettings
---@field url string
---@field timeout number  seconds

--- The client of the ISBN lookup service.
---@class traffic.Enrichment
---@field client hecate.http.Client  shared, with its pool of connections
---@field settings traffic.LookupSettings
---@overload fun(client: hecate.http.Client, settings: traffic.LookupSettings)
---  : traffic.Enrichment
local Enrichment = core.class("Enrichment")

--- Creates the client of the service at `settings.url`; every call is bounded
--- by `settings.timeout` seconds.
---@param client hecate.http.Client
---@param settings traffic.LookupSettings
function Enrichment:init(client, settings)
  self.client = client
  self.settings = settings
end

--- Looks an ISBN up. Returns the details, or nil and a reason: `unknown` (the
--- service has no such book), `timeout` (too slow), `unavailable` (the service
--- answered with an error), `unreachable` (no connection) or `bad_answer` (a
--- reply that is not what the contract says).
---@async
---@param isbn string
---@return traffic.Details? details
---@return string? reason
function Enrichment:lookup(isbn)
  local ok, response = pcall(self.client.get, self.client, self.settings.url .. "/isbn/" .. isbn, {
    request_timeout = self.settings.timeout,
    max_content = 64 * 1024,
  })
  if not ok then
    local failure = response
    if core.is_instance_of(failure, core.DeadlineExceededError) then return nil, "timeout" end
    if core.is_instance_of(failure, reactor.TransportError)
      or core.is_instance_of(failure, net.EndOfStreamError) then
      return nil, "unreachable"
    end
    if core.is_instance_of(failure, core.ProtocolError) or core.is_instance_of(failure, http.ParseError) then
      return nil, "bad_answer"
    end
    error(failure, 0)
  end
  -- Give the connection back to the pool whatever happens next.
  local result <close> = response
  if result.status == 404 then return nil, "unknown" end
  if not result:is_successful() then return nil, "unavailable" end
  local read, details = pcall(result.read_json, result)
  if not read then
    if core.is_instance_of(details, core.DeadlineExceededError) then return nil, "timeout" end
    return nil, "bad_answer"
  end
  if type(details) ~= "table" then return nil, "bad_answer" end
  return details, nil
end

return core.finalise(Enrichment)
