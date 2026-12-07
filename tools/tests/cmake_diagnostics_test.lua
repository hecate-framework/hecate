local test = require("hecate.test")
local diagnostics = require("lib.cmake_diagnostics")
local util = require("lib.util")
local T = test.Case("CmakeDiagnosticsTest")

local function write(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

function T:set_up()
  self.dir = assert(util.make_temp_dir(".hecate/tmp", "cmake-diagnostics-test"))
  util.mkdir(self.dir .. "/CMakeFiles")
end

function T:tear_down() util.remove_tree(self.dir) end

function T:test_tail_keeps_the_last_lines()
  write(self.dir .. "/log", "one\ntwo\nthree\nfour\n")
  self:assert_equal("three\nfour", diagnostics.tail(self.dir .. "/log", 2))
  self:assert_equal("one\ntwo\nthree\nfour", diagnostics.tail(self.dir .. "/log", 10))
end

function T:test_tail_of_a_missing_file_is_nil()
  self:assert_nil(diagnostics.tail(self.dir .. "/absent", 5))
end

function T:test_tail_cuts_a_very_long_line()
  write(self.dir .. "/log", ("x"):rep(100000) .. "\n")
  local text = diagnostics.tail(self.dir .. "/log", 5)
  self:assert_true(#text <= 4096, "a log with no line breaks stays small, got " .. #text)
end

function T:test_collect_names_the_logs_and_lists_the_generated_files()
  write(self.dir .. "/CMakeFiles/CMakeError.log", "first\nsecond error\n")
  write(self.dir .. "/CMakeFiles/CMakeOutput.log", "some output\n")
  local text = diagnostics.collect(self.dir, 10)
  self:assert_not_nil(text:find("CMakeError.log", 1, true), text)
  self:assert_not_nil(text:find("second error", 1, true), text)
  self:assert_not_nil(text:find("CMakeOutput.log", 1, true), text)
  self:assert_not_nil(text:find("some output", 1, true), text)
  self:assert_not_nil(text:find("CMakeFiles", 1, true), text)
end

function T:test_collect_of_a_directory_without_logs_says_so()
  local text = diagnostics.collect(self.dir .. "/never-created", 10)
  self:assert_not_nil(text:find("no CMake log", 1, true), text)
end

return require("hecate.core").finalise(T)
