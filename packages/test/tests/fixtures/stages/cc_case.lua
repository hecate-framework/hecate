local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
return dofile(here .. "/log_case.lua")("cc", 0.6, "y")
