-- The driver over the real module, every call on the worker thread (`inline = false`, see `driver_cases.lua`).
local test = require("hecate.test")
local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local T = test.Case("SqliteWorkerTest")
dofile(here:match("^(.*)/[^/]*$") .. "/driver_cases.lua")(T, false)
return T
