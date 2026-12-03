-- The feature module of the statistics. It reads the catalogue, so it
-- `requires` that module: the kernel starts the catalogue first and refuses
-- the application when the catalogue is missing.
local Statistics = require("bookshelf.statistics.service")
local StatisticsController = require("bookshelf.statistics.controller")

---@type hecate.kernel.FeatureModule
local statistics = {
  name = "statistics",
  requires = { "catalogue" },
  services = function(container)
    container:bind("statistics", Statistics, { lifetime = "singleton", requires = { "catalogue" } })
  end,
  routes = { StatisticsController },
}

return statistics
