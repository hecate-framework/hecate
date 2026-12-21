-- The NULL sentinel of result tuples and parameters.
global <const> require

local core = require("hecate.core")

--- The type of `sql.NULL`.
---@class hecate.sql.Null
---@overload fun(): hecate.sql.Null
local Null = core.value_class("Null")

--- Renders the sentinel.
---@return string
function Null:__tostring() return "NULL" end

core.finalise(Null)

--- SQL `NULL`: the value of an absent attribute in a result tuple, and the way to bind `NULL` as a parameter. It is
--- never `nil` (a Lua table cannot keep a `nil` member), and it is a unique, immutable object.
---@type hecate.sql.Null
local NULL = Null()

return NULL
