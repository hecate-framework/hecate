local test = require("hecate.test")
local task = require("tasks.check_workflows")
local T = test.Case("CheckWorkflowsTest")

function T:test_the_task_is_described_and_runnable()
  self:assert_equal("function", type(task.run))
  self:assert_true(#task.description > 0)
end

return require("hecate.core").finalise(T)
