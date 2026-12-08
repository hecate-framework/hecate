-- A test case whose one test sleeps and writes when it starts and ends (the same monotonic clock in every process), so
-- that a test can tell whether two files ran at the same time. Each file has a log of its own: appending to one file from
-- several processes at once is not safe on Windows.
local test = require("hecate.test")
local reactor = require("hecate.reactor")
local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
return function(name, seconds, collection)
  local function stamp(what)
    local file = assert(io.open(here .. "/out/" .. name .. ".txt", "a"))
    file:write(("%s %s %.4f\n"):format(name, what, require("luv").hrtime() / 1e9))
    file:close()
  end
  local T = test.Case("Stage" .. name:upper())
  T.collection = collection
  function T:test_sleeps()
    stamp("start")
    reactor.sleep(seconds or 1.0)
    stamp("end")
    self:assert_true(true)
  end
  return require("hecate.core").finalise(T)
end
