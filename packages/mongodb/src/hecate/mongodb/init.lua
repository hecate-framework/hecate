-- Public entry point of hecate.mongodb.
global <const> require

--- The MongoDB driver. Only the BSON codec is written yet.
---@class hecate.mongodb
---@field version string  the version of the package
---@field bson hecate.mongodb.bson  the BSON codec and its values
local mongodb = {
  version = "0.1.0",
}

mongodb.bson = require("hecate.mongodb.bson")

return mongodb
