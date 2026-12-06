-- The controller of the statistics: one read-only route.
local core = require("hecate.core")
local hecate = require("hecate")
local schemas = require("bookshelf.statistics.schemas")

---@class bookshelf.structured.StatisticsController : hecate.Controller
---@field statistics bookshelf.structured.Stats  the service
local StatisticsController = core.class("StatisticsController", hecate.Controller)

StatisticsController.prefix = "/statistics"
StatisticsController.dependencies = { statistics = "statistics" }

hecate.Controller.route(StatisticsController, {
  method = "GET", path = "/", name = "statistics.show", action = "show",
  summary = "Counts the authors and the books of the shelf",
  tags = { "statistics" },
  responses = { [200] = schemas.Statistics },
})

function StatisticsController:show()
  return self.statistics:summary()
end

core.finalise(StatisticsController)

return StatisticsController
