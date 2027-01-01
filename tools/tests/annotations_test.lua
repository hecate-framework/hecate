local test = require("hecate.test")
local annotations = require("lib.annotations")
local T = test.Case("AnnotationsTest")

local function scan(source) return annotations.scan("global <const> require\n" .. source) end

local CLASS = "--- A module.\n---@class hecate.x\nlocal M = {}\n\n"

function T:test_clean_module()
  local src = CLASS .. "--- Adds.\n---@param a integer\n---@param b integer\n---@return integer\n"
    .. "function M.add(a, b) return a + b end\n\nreturn M\n"
  self:assert_equal(0, #scan(src))
end

function T:test_missing_block()
  local hits = scan(CLASS .. "function M.f(a) return a end\n\nreturn M\n")
  self:assert_equal(1, #hits)
  self:assert_equal("M.f", hits[1].name)
end

function T:test_missing_param_and_return()
  local hits = scan(CLASS .. "--- Doc.\n---@param a integer\nfunction M.f(a, b) return a end\n\nreturn M\n")
  self:assert_equal(2, #hits)
end

function T:test_methods_skip_self_and_varargs_need_a_param()
  local ok = scan(CLASS .. "--- Doc.\nfunction M:f() end\n\nreturn M\n")
  self:assert_equal(0, #ok)
  local bad = scan(CLASS .. "--- Doc.\nfunction M.g(...) end\n\nreturn M\n")
  self:assert_equal(1, #bad)
end

function T:test_assigned_function_is_checked()
  self:assert_equal(1, #scan(CLASS .. "--- Doc.\nM.f = function(a) end\n\nreturn M\n"))
end

function T:test_absence_requires_nullable_return()
  local bad = scan(CLASS .. "--- Doc.\n---@param a any\n---@return integer\nfunction M.f(a)\n  if a then return nil end\n  return 1\nend\n\nreturn M\n")
  self:assert_equal(1, #bad)
  local good = scan(CLASS .. "--- Doc.\n---@param a any\n---@return integer?\nfunction M.f(a)\n  if a then return nil end\n  return 1\nend\n\nreturn M\n")
  self:assert_equal(0, #good)
  local union = scan(CLASS .. "--- Doc.\n---@return integer|nil  the value\nfunction M.f()\n  return nil\nend\n\nreturn M\n")
  self:assert_equal(0, #union)
end

function T:test_nested_function_returns_are_not_attributed()
  local src = CLASS .. "--- Doc.\nfunction M.f()\n  local g = function() return nil end\n  g()\nend\n\nreturn M\n"
  self:assert_equal(0, #scan(src))
end

function T:test_returns_in_strings_and_comments_are_ignored()
  local src = CLASS .. "--- Doc.\nfunction M.f()\n  local s = 'return nil end'\n  -- return 1\nend\n\nreturn M\n"
  self:assert_equal(0, #scan(src))
end

function T:test_private_and_underscore_are_not_exported()
  local src = CLASS .. "function M._hidden(a) return a end\n---@private\nfunction M.other(a) return a end\n\nreturn M\n"
  self:assert_equal(0, #scan(src))
end

function T:test_other_tables_and_indented_functions_are_not_seen()
  local src = CLASS .. "local helpers = {}\nfunction helpers.f(a) return a end\nlocal function g(a) return a end\n\nreturn M\n"
  self:assert_equal(0, #scan(src))
end

function T:test_exception_comment()
  self:assert_equal(0, #scan(CLASS .. "function M.f(a) return a end -- annotations-ok\n\nreturn M\n"))
end

function T:test_returned_table_needs_a_class_when_it_exports()
  local hits = scan("local M = {}\n\n--- Doc.\nfunction M.f() end\n\nreturn M\n")
  self:assert_equal(1, #hits)
  self:assert_equal("M", hits[1].name)
  self:assert_equal(0, #scan("local M = {}\n\nreturn M\n"))
end

function T:test_class_constructor_return_is_recognised()
  local src = "--- A.\n---@class hecate.A\nlocal A = core.class(\"A\")\n\nfunction A:run() end\n\nreturn core.finalise(A)\n"
  self:assert_equal(1, #scan(src))
end

function T:test_field_needs_a_comment()
  self:assert_equal(1, #scan(CLASS .. "M.LIMIT = 10\n\nreturn M\n"))
  self:assert_equal(0, #scan(CLASS .. "--- The limit.\nM.LIMIT = 10\n\nreturn M\n"))
  self:assert_equal(0, #scan(CLASS .. "M.alias = other.alias\n\nreturn M\n"))
end

function T:test_crlf_sources()
  local src = (CLASS .. "--- Doc.\n---@param a integer\n---@return integer?\nfunction M.f(a)\n  return nil\nend\n\nreturn M\n"):gsub("\n", "\r\n")
  self:assert_equal(0, #scan(src))
end

-- Complexity block (ADR 0035).
local function cscan(source)
  return annotations.scan("global <const> require\n" .. source, { complexity = true })
end

local function fn(description, tags)
  return CLASS .. description .. (tags or "---@param a integer\n---@return integer\n")
    .. "function M.f(a) return a end\n\nreturn M\n"
end

function T:test_complexity_is_not_checked_by_default()
  self:assert_equal(0, #scan(fn("--- Doc.\n")))
end

function T:test_complexity_block_is_required()
  local hits = cscan(fn("--- Doc.\n"))
  self:assert_equal(1, #hits)
  self:assert_equal("M.f", hits[1].name)
end

function T:test_complexity_constant()
  self:assert_equal(0, #cscan(fn("--- Doc.\n--- Complexity: time O(1), space O(1)\n")))
end

function T:test_complexity_variables_are_defined()
  local ok = fn("--- Doc.\n--- Complexity: time O(n log m), space O(n)\n--- n number of tuples\n--- m number of keys\n")
  self:assert_equal(0, #cscan(ok))
  local missing = fn("--- Doc.\n--- Complexity: time O(n log m), space O(n)\n--- n number of tuples\n")
  self:assert_equal(1, #cscan(missing))
  local unused = fn("--- Doc.\n--- Complexity: time O(1), space O(1)\n--- n number of tuples\n")
  self:assert_equal(1, #cscan(unused))
  local nomeaning = fn("--- Doc.\n--- Complexity: time O(n), space O(1)\n--- n\n")
  self:assert_equal(1, #cscan(nomeaning))
end

function T:test_complexity_qualifiers()
  self:assert_equal(0, #cscan(fn("--- Doc.\n--- Complexity: time O(1) amortised, space O(n) expected\n--- n size\n")))
  self:assert_equal(1, #cscan(fn("--- Doc.\n--- Complexity: time O(1) average, space O(1)\n")))
end

function T:test_complexity_malformed()
  self:assert_equal(1, #cscan(fn("--- Doc.\n--- Complexity: O(1)\n")))
  self:assert_equal(1, #cscan(fn("--- Doc.\n--- Complexity: time O(1), space 1\n")))
  self:assert_equal(1, #cscan(fn("--- Doc.\n--- Complexity: time O(1), space O(1)\n---\n--- n size\n")))
  self:assert_equal(1, #cscan(fn("--- Complexity: time O(1), space O(1)\n--- Doc after the block.\n")))
end

function T:test_complexity_powers_and_products()
  self:assert_equal(0, #cscan(fn("--- Doc.\n--- Complexity: time O(n * m^2), space O(n + m)\n--- n rows\n--- m columns\n")))
end

function T:test_complexity_exceptions_and_private()
  self:assert_equal(0, #cscan(CLASS .. "--- Doc.\n---@private\nfunction M.f() end\n\nreturn M\n"))
  self:assert_equal(0, #cscan(CLASS .. "function M.f() end -- annotations-ok\n\nreturn M\n"))
end

function T:test_complexity_applies_to_typed_functions()
  local src = CLASS .. "--- Doc.\n---@type fun(a: integer): integer\nfunction M.f(a) return a end\n\nreturn M\n"
  self:assert_equal(1, #cscan(src))
end

function T:test_reference_function_page_needs_the_complexity_row()
  local page = "# hecate.sql.bind\n\nBinds.\n\n%s## Syntax\n\n```lua\nfunction sql.bind() end\n```\n"
  self:assert_equal({ "hecate.sql.bind" }, annotations.missing_rows(page:format("")))
  self:assert_equal({}, annotations.missing_rows(page:format("**Complexity**: time `O(1)`, space `O(1)`.\n\n")))
end

function T:test_reference_class_page_needs_a_row_per_function_and_method()
  local member = "#### `%s` {#x}\n\nDoes.\n\n%s```lua\n%s()\n```\n\n"
  local page = "# hecate.sql.Pool\n\n## Parameters and return values\n\n### Fields\n\n"
    .. "#### `size` {#size}\n\nSize.\n\nType: `integer`.\n\n### Methods\n\n"
    .. member:format("Pool:acquire", "**Complexity**: time `O(1)`, space `O(1)`.\n\n", "Pool:acquire")
    .. member:format("Pool:close", "", "Pool:close")
    .. "## Errors raised\n\n**Complexity**: elsewhere.\n"
  self:assert_equal({ "Pool:close" }, annotations.missing_rows(page))
end

function T:test_reference_option_callbacks_are_not_functions_of_the_library()
  local page = "\n# hecate.sql.%s\n\n## Syntax\n\n### Fields\n\n#### `%s.connect` {#connect}\n\n```lua\nX.connect()\n```\n"
  self:assert_equal({}, annotations.missing_rows(page:format("PoolOptions", "PoolOptions")))
  self:assert_equal({ "Driver.connect" }, annotations.missing_rows(page:format("Driver", "Driver")))
end

return require("hecate.core").finalise(T)
