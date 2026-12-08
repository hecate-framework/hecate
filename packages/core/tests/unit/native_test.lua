local test = require("hecate.test")
local core = require("hecate.core")
local T = test.Case("NativeTest")

function T:set_up()
  self.names = {}
end

function T:tear_down()
  for _, name in ipairs(self.names) do
    package.loaded[name] = nil
    package.preload[name] = nil
  end
end

--- Registers a module that `require` finds through `package.preload`.
local function preload(self, name, loader)
  self.names[#self.names + 1] = name
  package.preload[name] = loader
end

function T:test_it_is_exported_by_the_core_module()
  self:assert_equal("function", type(core.require_native))
end

function T:test_it_returns_the_module_like_require_does()
  local module = {}
  preload(self, "hecate_test_native_a", function() return module end)
  self:assert_equal(module, core.require_native("hecate_test_native_a"))
  self:assert_equal(module, require("hecate_test_native_a"))
end

function T:test_a_module_already_loaded_is_returned_without_loading_again()
  local count = 0
  preload(self, "hecate_test_native_b", function() count = count + 1; return {} end)
  local first = core.require_native("hecate_test_native_b")
  self:assert_equal(first, core.require_native("hecate_test_native_b"))
  self:assert_equal(1, count)
end

function T:test_the_module_is_loaded_on_a_thread_other_than_the_caller()
  local seen
  preload(self, "hecate_test_native_c", function() seen = coroutine.running(); return {} end)
  core.require_native("hecate_test_native_c")
  self:assert_true(seen ~= coroutine.running())
end

function T:test_the_loading_thread_survives_a_collection()
  local ref
  preload(self, "hecate_test_native_d", function()
    ref = setmetatable({ coroutine.running() }, { __mode = "v" })
    return {}
  end)
  core.require_native("hecate_test_native_d")
  collectgarbage()
  collectgarbage()
  self:assert_not_nil(ref[1], "the thread that loaded the module was collected")
end

function T:test_a_failure_of_the_loading_is_raised_unchanged()
  preload(self, "hecate_test_native_e", function() error("boom", 0) end)
  local ok, message = pcall(core.require_native, "hecate_test_native_e")
  self:assert_false(ok)
  self:assert_equal("boom", message)
end

function T:test_a_module_that_does_not_exist_raises_the_message_of_require()
  local ok, message = pcall(core.require_native, "hecate_test_native_missing")
  self:assert_false(ok)
  self:assert_true(message:find("module 'hecate_test_native_missing' not found", 1, true) ~= nil)
end

function T:test_a_name_that_is_not_a_string_is_refused()
  local ok = pcall(core.require_native, 42)
  self:assert_false(ok)
end

return T
