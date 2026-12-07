-- OQ-162, the hazard itself, in a process of its own: the native encoder is loaded on first use, and here that first use
-- is inside a coroutine that is collected right after. Whatever thread the binding library of the encoder remembers must
-- then still be valid when the encoder returns an error of its own. The check runs in a child interpreter (the module is
-- already loaded in this process, and a crash must not take the test run with it); a crash makes the child's output differ.
local test = require("hecate.test")
local T = test.Case("JsonEncodeLoaderThreadTest")

local is_windows = package.config:sub(1, 1) == "\\"

local SCRIPT = [[
package.path = %q
package.cpath = %q
local first = coroutine.create(function() return require("hecate.json").encode({ 1, 2, 3 }) end)
assert(coroutine.resume(first))
first = nil
collectgarbage()
collectgarbage()
-- reuse what the collection freed: small objects of every size, and threads (the same kind of object as the one freed)
local churn = {}
for index = 1, 20000 do
  churn[index] = { index, tostring(index), coroutine.create(function() end) }
end
churn = nil
collectgarbage()
local json = require("hecate.json")
local without_iterator = setmetatable({}, { __pairs = function() return nil end })
for round = 1, 300 do
  local ok, err = pcall(json.encode, without_iterator)
  assert(not ok and tostring(err):find("iterator function", 1, true), "round " .. round)
  if round %% 50 == 0 then collectgarbage() end
end
io.write("survived")
]]

--- The interpreter that runs this process, or `lua`.
local function interpreter()
  return arg and arg[-1] or "lua"
end

function T:test_the_first_use_inside_a_collected_coroutine_leaves_no_dangling_thread()
  local base = os.tmpname()
  local path = base .. ".lua"
  local file = assert(io.open(path, "w"))
  file:write(SCRIPT:format(package.path, package.cpath))
  file:close()
  local command = ('"%s" "%s" 2>&1'):format(interpreter(), path)
  if is_windows then command = '"' .. command .. '"' end
  -- Without the fix a run crashes about four times in five (it depends on what the heap reuses): three runs make a miss rare.
  for run = 1, 3 do
    local pipe = assert(io.popen(command))
    local output = pipe:read("a")
    pipe:close()
    if output ~= "survived" then
      os.remove(path)
      os.remove(base)
      self:fail(("run %d of the child interpreter did not survive; its output: %q"):format(run, output))
    end
  end
  os.remove(path)
  os.remove(base)
end

return require("hecate.core").finalise(T)
