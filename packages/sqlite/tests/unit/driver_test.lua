-- The driver over the real module, short reads on the calling thread (see `driver_cases.lua`).
local test = require("hecate.test")
local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local T = test.Case("SqliteDriverTest")
dofile(here:match("^(.*)/[^/]*$") .. "/driver_cases.lua")(T, true)
return T
