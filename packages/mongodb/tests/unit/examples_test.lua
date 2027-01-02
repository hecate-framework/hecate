-- The examples included in the reference pages are tested files (`hecate.test.examples`).
local test = require("hecate.test")
local examples = require("hecate.test.examples")
local T = test.Case("MongodbExamplesTest")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/unit/") .. "/examples"

function T:test_every_example_runs_and_prints_what_it_says()
  local problems = examples.run(directory .. "/hecate.mongodb.bson.encode.lua")
  if problems then self:fail(problems) end
end

return require("hecate.core").finalise(T)
