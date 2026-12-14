-- A dependency constraint of `hecate.project.lua` keeps the LuaRocks syntax.
-- `satisfies` tells whether a version fulfils it, without starting LuaRocks.
local constraint = require("hecate.cli.constraint")

print(("%s %s"):format(constraint.satisfies("0.3.5", "~> 0.3"), constraint.satisfies("0.4", "~> 0.3")))
-- Prints: true false
print(constraint.satisfies("1.5", ">= 1.0, < 2.0"))
-- Prints: true
