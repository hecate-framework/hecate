-- The one place that knows which database runs: the scheme of the URL
-- chooses the driver. Everything else speaks `hecate.sql`.
local sql = require("hecate.sql")

local database = {}

local DRIVERS = {
  postgresql = "hecate.postgresql",
  postgres = "hecate.postgresql",
  mysql = "hecate.mysql",
  mariadb = "hecate.mysql",
  sqlite = "hecate.sqlite",
}

--- A pool of connections to the database that `url` names.
---@param url string
---@param size? integer
---@return hecate.sql.Pool
function database.pool(url, size)
  local scheme = sql.parse_url(url).scheme
  local module = DRIVERS[scheme]
  if not module then error("crud: no driver for the scheme " .. scheme, 2) end
  return sql.Pool({
    driver = require(module).Driver(),
    url = url,
    max_size = size,
  })
end

return database
