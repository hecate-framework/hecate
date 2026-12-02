-- Finalisation: what is checked when a class is declared, not when it is
-- used. Run it from the project directory:
-- `hecate run tour/classes_finalise.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")

local Shelvable = core.interface("Shelvable", { "shelf_mark" })

-- A class that forgets a method of its interface fails at finalisation, when
-- the program loads it, not when a request finally calls the method.
local Pamphlet = core.class("ShelfPamphlet", nil, { implements = { Shelvable } })
local finalised, failure = pcall(core.finalise, Pamphlet)
print(finalised, core.name(failure))
-- Prints: false	ConformanceError
print(failure.message:match("missing method %S+"))
-- Prints: missing method shelf_mark

-- Two traits that give different methods under one name are a conflict.
local Plain = core.trait("Plain", { label = function() return "plain" end })
local Fancy = core.trait("Fancy", { label = function() return "fancy" end })
local Clash = core.class("ShelfClash", nil, { traits = { Plain, Fancy } })
local ok, conflict = pcall(core.finalise, Clash)
print(ok, core.name(conflict))
-- Prints: false	ConformanceError

-- The class decides: here the second trait gives up `label` and offers it
-- under another name.
local Resolved = core.class("ShelfResolved", nil, {
  traits = { Plain, { Fancy, exclude = { "label" }, alias = { label = "fancy_label" } } },
})
core.finalise(Resolved)
print(Resolved():label(), Resolved():fancy_label())
-- Prints: plain	fancy

-- An instance cannot be made before the class is finalised.
local Draft = core.class("ShelfDraft")
local made, early = pcall(function() return Draft() end)
print(made, core.name(early))
-- Prints: false	ConformanceError
