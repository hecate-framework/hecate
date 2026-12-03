-- The composition root of the services: what each one needs, and how long
-- one instance lives. The container checks the whole graph at boot.
local core = require("hecate.core")
local http = require("hecate.http")
local container = require("hecate.container")
local Enrichment = require("bookshelf.enrichment")

local services = {}

--- The clock of the application: the one place that knows what time it is.
---@class traffic.Clock
---@overload fun(): traffic.Clock
local Clock = core.class("Clock")
function Clock:now() return os.time() end
services.Clock = core.finalise(Clock)

--- What one request did, written down while it runs and kept when it ends.
---@class traffic.Audit
---@field notes string[]
---@field clock traffic.Clock
---@field trail table[]
---@overload fun(clock: traffic.Clock, trail: table[]): traffic.Audit
local Audit = core.class("Audit")

---@param clock traffic.Clock
---@param trail table[]  shared by every request: where finished audits go
function Audit:init(clock, trail)
  self.clock, self.trail, self.notes = clock, trail, {}
end

--- Writes down one thing the request did.
---@param text string
function Audit:note(text) self.notes[#self.notes + 1] = text end

--- Called by the container when the request ends: the audit joins the trail.
function Audit:__close()
  self.trail[#self.trail + 1] = { at = self.clock:now(), notes = self.notes }
end
services.Audit = core.finalise(Audit)

--- What the services are built from.
---@class traffic.ServiceOptions
---@field shelf traffic.Store  the catalogue
---@field lookup_url string  where the lookup service is
---@field lookup_timeout number  seconds one lookup may take

--- Binds the services of the bookshelf.
---@param binder hecate.container.Container
---@param options traffic.ServiceOptions
function services.bind(binder, options)
  binder:bind("clock", Clock, { lifetime = container.Lifetime.singleton })
  binder:bind("shelf", function() return options.shelf end, { lifetime = "singleton" })
  binder:bind("audit_trail", function() return {} end, { lifetime = "singleton" })
  binder:bind("lookup_settings", function()
    return { url = options.lookup_url, timeout = options.lookup_timeout }
  end, { lifetime = "singleton" })
  binder:bind("http_client", function() return http.Client({ request_timeout = 10 }) end,
    { lifetime = "singleton" })
  binder:bind("enrichment", Enrichment, {
    lifetime = "singleton",
    requires = { "http_client", "lookup_settings" },
  })
  binder:bind("audit", Audit, { lifetime = "scoped", requires = { "clock", "audit_trail" } })
end

return services
