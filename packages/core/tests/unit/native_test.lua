local test = require("hecate.test")
local core = require("hecate.core")
local T = test.Case("NativeTest")

function T:set_up()
  self.names = {}
end

function T:tear_down()
  if self.restore then self.restore() end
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

--- Replaces `package.searchpath` and `package.loadlib` for the duration of a test: `variants` maps the name of a module
--- to the file of its musl variant, and `loadlib` stands for the dynamic loader.
local function with_variants(self, variants, loadlib)
  local searchpath, original_loadlib = package.searchpath, package.loadlib
  ---@diagnostic disable-next-line: duplicate-set-field
  package.searchpath = function(name, path, ...)
    if variants[name] then return variants[name] end
    return searchpath(name, path, ...)
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  package.loadlib = loadlib
  self.restore = function()
    package.searchpath, package.loadlib = searchpath, original_loadlib
  end
end

function T:test_a_module_that_cannot_be_loaded_falls_back_to_its_musl_variant()
  -- A Linux binary rock holds two builds of a native module, for glibc and for musl; LuaRocks names both `linux-<cpu>`, so
  -- the loader tries the plain one and, when the system refuses it (another libc), the variant `<name>_musl`.
  local module = { variant = "musl" }
  preload(self, "hecate_test_native_f", function() error("libc.so.6: cannot open shared object file", 0) end)
  local asked
  with_variants(self, { hecate_test_native_f_musl = "/lib/hecate_test_native_f_musl.so" }, function(path, symbol)
    asked = { path, symbol }
    return function(name, file) module.name, module.file = name, file return module end
  end)
  local loaded = core.require_native("hecate_test_native_f")
  self:assert_equal(module, loaded)
  self:assert_equal("/lib/hecate_test_native_f_musl.so", asked[1])
  self:assert_equal("luaopen_hecate_test_native_f", asked[2], "the entry point of the plain name")
  self:assert_equal("hecate_test_native_f", module.name)
  self:assert_equal(module, package.loaded["hecate_test_native_f"], "later requires find it")
  self:assert_equal(module, require("hecate_test_native_f"))
end

function T:test_the_entry_point_name_follows_the_rules_of_require()
  preload(self, "hecate_test_native_g.sub", function() error("refused", 0) end)
  local symbol
  with_variants(self, { ["hecate_test_native_g.sub_musl"] = "/lib/x.so" }, function(_, s) symbol = s return function() return {} end end)
  core.require_native("hecate_test_native_g.sub")
  self:assert_equal("luaopen_hecate_test_native_g_sub", symbol)
end

function T:test_the_error_of_the_plain_module_is_raised_when_the_variant_cannot_be_loaded_either()
  preload(self, "hecate_test_native_h", function() error("plain failure", 0) end)
  with_variants(self, { hecate_test_native_h_musl = "/lib/h_musl.so" }, function() return nil, "dlopen failed", "open" end)
  local ok, message = pcall(core.require_native, "hecate_test_native_h")
  self:assert_false(ok)
  self:assert_equal("plain failure", message)
end

function T:test_the_variant_is_not_looked_for_when_the_plain_module_loads()
  local looked = false
  preload(self, "hecate_test_native_i", function() return { plain = true } end)
  with_variants(self, { hecate_test_native_i_musl = "/lib/i_musl.so" }, function() looked = true return function() return {} end end)
  self:assert_true(core.require_native("hecate_test_native_i").plain)
  self:assert_false(looked)
end

function T:test_a_name_that_is_not_a_string_is_refused()
  local ok = pcall(core.require_native, 42)
  self:assert_false(ok)
end

return T
