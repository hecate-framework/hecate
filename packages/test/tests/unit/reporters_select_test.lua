-- Choosing reporters by name and giving one a file: `console`, `tap`, `junit`, `json`, each with an optional `:<file>`
-- (a CI wants the console on the terminal and JUnit XML in a file; an IDE reads the XML or the JSON lines).
local core = require("hecate.core")
local hecate_test = require("hecate.test")
local T = hecate_test.Case("ReportersSelectTest")
T.synchronous = true -- its tests run a Runner, which cannot nest in the reactor of a test

local build = require("hecate.test.reporters.select").build

local Sample = hecate_test.Case("SelectSample")
function Sample:test_passes() self:assert_true(true) end
function Sample:test_fails() self:assert_equal(1, 2) end
core.finalise(Sample)

--- Runs `Sample` with a reporter built from `specs` and returns what went to the standard output and to the files.
local function run(specs, options)
  local out, files = {}, {}
  options = options or {}
  options.write = function(text) out[#out + 1] = text end
  options.open = options.open or function(path)
    local chunks = {}
    files[path] = chunks
    return { write = function(_, text) chunks[#chunks + 1] = text return true end, close = function() chunks.closed = true end }
  end
  options.console = options.console or { live = false, color = false }
  local reporter, close = build(specs, options)
  hecate_test.Runner({ reporter = reporter }):run({ Sample })
  close()
  local written = {}
  for path, chunks in pairs(files) do written[path] = { text = table.concat(chunks), closed = chunks.closed } end
  return table.concat(out), written
end

function T:test_the_default_is_the_console_on_the_standard_output()
  local out, files = run(nil)
  self:assert_match("Running 2 test%(s%)", out)
  self:assert_equal(nil, next(files))
end

function T:test_tap_and_json_lines_can_go_to_the_standard_output()
  self:assert_match("^TAP version 14", (run({ "tap" })))
  self:assert_match('"type":"run_started"', (run({ "json" })))
end

function T:test_a_reporter_with_a_file_writes_there_and_leaves_the_standard_output_alone()
  local out, files = run({ "junit:reports/junit.xml" })
  self:assert_equal("", out)
  self:assert_match("<testsuites", files["reports/junit.xml"].text)
  self:assert_true(files["reports/junit.xml"].closed, "the file is closed at the end")
end

function T:test_the_console_and_a_file_together()
  local out, files = run({ "console", "junit:junit.xml", "tap:run.tap" })
  self:assert_match("Running 2 test%(s%)", out)
  self:assert_match("<testsuites", files["junit.xml"].text)
  self:assert_match("^TAP version 14", files["run.tap"].text)
end

function T:test_a_path_with_a_colon_keeps_it()
  local _, files = run({ "junit:C:\\out\\junit.xml" })
  self:assert_not_nil(files["C:\\out\\junit.xml"])
end

function T:test_two_reporters_on_the_standard_output_are_refused()
  self:assert_error(function() build({ "console", "tap" }, { write = function() end }) end,
    { class = core.ArgumentError, pattern = "standard output" })
end

function T:test_an_unknown_reporter_is_refused_with_the_known_names()
  self:assert_error(function() build({ "xunit" }, { write = function() end }) end,
    { class = core.ArgumentError, pattern = "console, tap, junit, json" })
end

function T:test_the_same_file_twice_and_an_empty_file_name_are_refused()
  local options = { write = function() end, open = function() return { write = function() end, close = function() end } end }
  self:assert_error(function() build({ "junit:a.xml", "tap:a.xml" }, options) end, { class = core.ArgumentError, pattern = "twice" })
  self:assert_error(function() build({ "junit:" }, options) end, { class = core.ArgumentError, pattern = "file name" })
end

function T:test_a_file_that_cannot_be_opened_is_refused_and_the_others_are_closed()
  local closed = 0
  local options = {
    write = function() end,
    open = function(path)
      if path == "bad/x.xml" then return nil, "no such directory" end
      return { write = function() end, close = function() closed = closed + 1 end }
    end,
  }
  self:assert_error(function() build({ "tap:ok.tap", "junit:bad/x.xml" }, options) end,
    { class = core.ArgumentError, pattern = "no such directory" })
  self:assert_equal(1, closed)
end

return core.finalise(T)
