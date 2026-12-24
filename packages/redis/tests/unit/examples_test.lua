-- The examples included in the reference pages are tested files (`hecate.test.examples`). They need a server:
-- `HECATE_REDIS_URL` (a service container in CI), or a `redis-server` started here on a free port.
local test = require("hecate.test")
local examples = require("hecate.test.examples")
local T = test.Case("RedisExamplesTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/unit/") .. "/examples"
local NAMES = {
  "hecate.redis.connect", "hecate.redis.Connection.pipeline", "hecate.redis.Connection.transaction",
  "hecate.redis.Connection.subscribe",
}

function T:test_every_example_runs_and_prints_what_it_says()
  if not os.getenv("HECATE_REDIS_URL") then
    if os.getenv("HECATE_REQUIRE_REDIS") == "1" then self:fail("set HECATE_REDIS_URL to run the examples") end
    print("SKIP the redis examples: HECATE_REDIS_URL is not set")
    return
  end
  local problems = {}
  for _, name in ipairs(NAMES) do
    problems[#problems + 1] = examples.run(("%s/%s.lua"):format(directory, name))
  end
  if #problems > 0 then self:fail(table.concat(problems, "\n")) end
end

return require("hecate.core").finalise(T)
