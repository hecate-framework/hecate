local hecate_test = require("hecate.test")
local examples = require("hecate.test.examples")
local T = hecate_test.Case("ExamplesRunnerTest")


local function outputs(list)
  local result = {}
  for index, pair in ipairs(list) do result[index] = { line = pair[1], text = pair[2] } end
  return result
end

function T:test_each_print_followed_by_its_block_passes()
  local source = "print('a')\n-- Prints: a\nprint('b')\n-- Prints: b\n"
  self:assert_nil(examples.compare(source, outputs({ { 1, "a" }, { 3, "b" } })))
end

function T:test_a_block_continues_on_the_comment_lines_that_follow_it()
  local source = "print('a\\nb')\n-- Prints: a\n-- b\nlocal x = 1\n"
  self:assert_nil(examples.compare(source, outputs({ { 1, "a" }, { 1, "b" } })))
end

function T:test_output_gathered_at_the_end_is_refused()
  local source = "print('a')\nprint('b')\n-- Prints: a\n-- b\n"
  local problem = examples.compare(source, outputs({ { 1, "a" }, { 2, "b" } }))
  self:assert_not_nil(problem and problem:find("same `-- Prints:` block", 1, true), problem)
end

function T:test_a_block_separated_from_its_line_is_refused()
  local source = "print('a')\nlocal x = 1\n\n-- Prints: a\n"
  local problem = examples.compare(source, outputs({ { 1, "a" } }))
  self:assert_not_nil(problem and problem:find("not directly under", 1, true), problem)
end

function T:test_the_rest_of_the_statement_may_stand_between_the_line_and_its_block()
  local source = "for i = 1, 2 do\n  print(i)\nend\n-- Prints: 1\n-- 2\n"
  self:assert_nil(examples.compare(source, outputs({ { 2, "1" }, { 2, "2" } })))
end

function T:test_output_without_a_block_is_refused()
  local problem = examples.compare("local x = 1\nprint('a')\n", outputs({ { 2, "a" } }))
  self:assert_not_nil(problem and problem:find("no `-- Prints:` block follows", 1, true), problem)
end

function T:test_a_block_nothing_prints_is_refused()
  local problem = examples.compare("local x = 1\n-- Prints: a\n", {})
  self:assert_not_nil(problem and problem:find("nothing printed it", 1, true), problem)
end

function T:test_a_different_output_is_refused()
  local problem = examples.compare("print('b')\n-- Prints: a\n", outputs({ { 1, "b" } }))
  self:assert_not_nil(problem and problem:find("expects", 1, true), problem)
end

function T:test_run_attributes_each_print_to_its_line_in_the_example()
  local path = os.tmpname()
  local file = assert(io.open(path, "wb"))
  file:write("local function each(f) f() end\neach(function()\n  print('inner')\n  -- Prints: inner\nend)\n"
    .. "print(1, nil)\n-- Prints: 1\tnil\n")
  file:close()
  local ok, problem = pcall(examples.run, path)
  os.remove(path)
  self:assert_true(ok, tostring(problem))
  self:assert_nil(problem, problem)
end

function T:test_run_reports_an_error_of_the_example()
  local path = os.tmpname()
  local file = assert(io.open(path, "wb"))
  file:write("error('broken')\n")
  file:close()
  local ok, problem = pcall(examples.run, path)
  os.remove(path)
  self:assert_true(ok, tostring(problem))
  self:assert_not_nil(problem and problem:find("broken", 1, true), problem)
end

-- Review findings of 2026-11-12 (test-engineer).

function T:test_ordinary_code_between_a_print_and_its_block_is_refused()
  local problem = examples.compare("print('a')\nlocal x = 1\nlocal y = 2\n-- Prints: a\n", outputs({ { 1, "a" } }))
  self:assert_not_nil(problem and problem:find("not directly under", 1, true), problem)
end

function T:test_a_block_under_a_line_that_prints_nothing_is_refused()
  local problem = examples.compare("print('a')\nquiet()\n-- Prints: a\n", outputs({ { 1, "a" } }))
  self:assert_not_nil(problem and problem:find("not directly under", 1, true), problem)
end

function T:test_the_arguments_of_a_multi_line_print_may_stand_before_its_block()
  local source = "print(\n  'a',\n  'b'\n)\n-- Prints: a\tb\n"
  self:assert_nil(examples.compare(source, outputs({ { 1, "a\tb" } })))
end

function T:test_a_prints_line_inside_a_long_comment_or_string_is_not_a_block()
  local source = "print('a')\n-- Prints: a\nlocal s = [[\n-- Prints: b\n]]\n--[[\n-- Prints: c\n]]\n"
  self:assert_nil(examples.compare(source, outputs({ { 1, "a" } })))
end

function T:test_output_not_attributable_to_a_line_is_refused()
  local problem = examples.compare("print('a')\n-- Prints: a\n", outputs({ { 0, "a" } }))
  self:assert_not_nil(problem and problem:find("not attributable", 1, true), problem)
end

local function with_file(text, fn)
  local path = os.tmpname()
  local file = assert(io.open(path, "wb"))
  file:write(text)
  file:close()
  local ok, result = pcall(fn, path)
  os.remove(path)
  if not ok then error(result, 0) end
  return result
end

function T:test_print_through_the_global_table_is_captured()
  local problem = with_file("_G.print('a')\n-- Prints: a\n", examples.run)
  self:assert_nil(problem, problem)
end

function T:test_writing_to_the_standard_output_is_refused()
  local problem = with_file("io.write('a\\n')\n", examples.run)
  self:assert_not_nil(problem and problem:find("print", 1, true), problem)
end

return require("hecate.core").finalise(T)
