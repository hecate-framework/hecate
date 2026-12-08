-- Console reporter: one line per suite with a loading bar of its tests, the details of every
-- failure and error at the end, a summary line. Output for people, in two modes:
--   * live (a terminal): the line of the running suite is redrawn in place as tests finish;
--   * plain (pipes, CI, IDE consoles): each suite line is written once, completed, with no cursor control.
-- Colour is separate from the mode. All escape sequences come from `reporters.ansi`.
global <const> require, io, ipairs, math, table, tostring, error, type

local core = require("hecate.core")
local ansi = require("hecate.test.reporters.ansi")
local terminal = require("hecate.test.reporters.terminal")

--- Options of a console reporter (those of `hecate.test.TerminalOptions` too).
---@class hecate.test.ConsoleOptions : hecate.test.TerminalOptions
---@field write? fun(text: string)  receives the output, default `io.stdout:write` then flush
---@field bar_width? integer  most cells of a loading bar (default 40)
---@field rerun_command? string  the command that runs the tests (for example `hecate test`): after the failures the reporter prints it with a `--filter` for each failed test (default: nothing printed)
---@field full_trace? boolean  keep the frames of the framework in the traceback of an error (default false: only the frames of your code)
---@field announce? "none"|"suite"|"test"  in the plain mode, write a line `RUN<TAB>name` when a suite (a test file) starts, or when a test starts too, so that a failure or a hang names what was running (default `"none"`; a terminal shows its live progress line instead)

--- Writes the events of a run for a person.
---@class hecate.test.ConsoleReporter : hecate.test.Reporter
---@overload fun(options?: hecate.test.ConsoleOptions): hecate.test.ConsoleReporter
local ConsoleReporter = core.class("ConsoleReporter")

local DEFAULT_BAR_WIDTH = 40
local TAB_COLUMNS = 8 -- a tab counts as the next multiple of 8 columns; the line starts with a 4-letter word
local MIN_NAME, MIN_CELLS, MIN_ROOM = 10, 10, 4

local STATUS_WORD = { passed = "PASS", failed = "FAIL", errored = "ERROR" }
local STATUS_COLOR = { passed = "green", failed = "red", errored = "red" }

--- Creates a console reporter.
---@param options? hecate.test.ConsoleOptions
function ConsoleReporter:init(options)
  local reporter_options = require("hecate.test.reporters.options")
  options = reporter_options.check("ConsoleReporter", options,
    { color = true, live = true, width = true, is_tty = true, getenv = true, bar_width = true, full_trace = true, rerun_command = true,
      announce = true })
  self._write = reporter_options.writer(options, true)
  local resolved = terminal.resolve(options)
  self._color, self._live, self._width = resolved.color, resolved.live, resolved.width
  self._bar_width = options.bar_width or DEFAULT_BAR_WIDTH
  self._full_trace = options.full_trace == true
  if options.rerun_command ~= nil and type(options.rerun_command) ~= "string" then
    error(core.ArgumentError("test.ConsoleReporter: rerun_command must be a string"), 3)
  end
  self._rerun_command = options.rerun_command
  local announce = options.announce or "none"
  if announce ~= "none" and announce ~= "suite" and announce ~= "test" then
    error(core.ArgumentError("test.ConsoleReporter: announce must be \"none\", \"suite\" or \"test\""), 3)
  end
  self._announce = announce
  self._problems = {}
  self._suite = nil
end

-- A traceback without the frames of the framework (the runner, the reactor internals, the protected calls that wrap a
-- test): what remains are the frames of the code under test.
local function own_frames(trace)
  local kept = {}
  for line in (trace .. "\n"):gmatch("(.-)\n") do
    local internal = line:find("[/\\]hecate[/\\]test[/\\]") or line:find("[/\\]hecate[/\\]reactor[/\\]")
      or line:find("%[C%]: in global 'x?pcall'") or line:find("%(%.%.%.tail calls%.%.%.%)")
    if not internal and line ~= "" then kept[#kept + 1] = line end
  end
  if #kept <= 1 then kept[#kept + 1] = "\t(no frame of your code; use full_trace to see the framework's)" end
  return table.concat(kept, "\n")
end

local function plural(count, word) return ("%d %s%s"):format(count, word, count == 1 and "" or "s") end

local function digits(number) return #tostring(number) end

-- Keeps the end of a name that does not fit: the tail of a path is what tells files apart.
local function fit(name, room)
  if #name <= room then return name end
  return "..." .. name:sub(#name - room + 4)
end

-- Lays out the line of a suite whose statistics read `stats`: the name (shortened when it must be)
-- and the number of cells of the loading bar, so that the line never exceeds the width. When it
-- does not fit, the name is shortened first (down to MIN_NAME), then the bar (down to MIN_CELLS, then
-- one cell), and only then the name again (down to a few letters).
local function layout(self, stats)
  local suite = self._suite
  local available = self._width - (TAB_COLUMNS + 1 + #stats + 3) -- tab, space, statistics, " [" and "]"
  local wanted = math.max(1, math.min(suite.total, self._bar_width))
  local room = math.max(MIN_NAME, math.min(#suite.name, available - math.min(wanted, MIN_CELLS)))
  local name = fit(suite.name, room)
  local cells = math.min(wanted, available - #name)
  if cells < 1 then
    cells = 1
    name = fit(suite.name, math.max(MIN_ROOM, available - 1))
  end
  return name, cells
end

-- The statistics a live line reserves room for: three digits of assertions (a line that outgrows
-- them is a column or two longer), as many digits of failures and errors as there are tests.
local function reserved_stats(self)
  local nines = ("9"):rep(digits(self._suite.total))
  return ("(999 assertions, %s failed, %s errored)"):format(nines, nines)
end

-- The cell that stands for test `index` (1-based): proportional when there are more tests than cells.
local function cell_of(index, total, cells)
  if total <= cells then return index end
  return (index - 1) * cells // total + 1
end

-- Draws the bar: a cell is red when a test it stands for failed or errored, green when every test
-- it stands for passed, blank while some has not finished.
local function draw_bar(self, cells)
  local suite = self._suite
  local size, finished, failed = {}, {}, {}
  for cell = 1, cells do size[cell], finished[cell], failed[cell] = 0, 0, 0 end
  for index = 1, suite.total do
    local cell = cell_of(index, suite.total, cells)
    size[cell] = size[cell] + 1
    local status = suite.statuses[index]
    if status then finished[cell] = finished[cell] + 1 end
    if status and status ~= "passed" then failed[cell] = failed[cell] + 1 end
  end
  local parts = {}
  for cell = 1, cells do
    if failed[cell] > 0 then
      -- without colour a red cell would look like a green one: it is an "F"
      parts[cell] = self._color and ansi.paint(".", "red", true) or "F"
    elseif finished[cell] == size[cell] then
      parts[cell] = ansi.paint(".", "green", self._color)
    else
      parts[cell] = " "
    end
  end
  return table.concat(parts)
end

-- The line of the running suite: orange TEST word, "in progress", the bar so far.
local function progress_line(self)
  local name, cells = layout(self, reserved_stats(self))
  return ("%s\t%s (in progress...) [%s]"):format(ansi.paint("TEST", "orange", self._color), name, draw_bar(self, cells))
end

-- The line of a finished suite. A live line keeps the size of the bar it had while in progress.
local function final_line(self, summary)
  local status = (summary.failed + summary.errored) == 0 and "passed" or "failed"
  local stats = ("(%s, %d failed, %d errored)"):format(
    plural(summary.assertions, "assertion"), summary.failed, summary.errored)
  -- a live line keeps the room it reserved, and gives way when the figures outgrow it
  local reserved = self._live and reserved_stats(self) or stats
  local name, cells = layout(self, #reserved > #stats and reserved or stats)
  return ("%s\t%s %s [%s]"):format(
    ansi.paint(STATUS_WORD[status], STATUS_COLOR[status], self._color), name, stats, draw_bar(self, cells))
end

--- Handles one event of the run.
---@param event hecate.test.Event
function ConsoleReporter:handle(event)
  local kind = event.type
  if kind == "run_started" then
    self._write(("Running %d test(s)\n"):format(event.total))
  elseif kind == "suite_started" then
    self._suite = { name = event.suite, total = event.total, statuses = {} }
    if self._live then self._write(progress_line(self))
    elseif self._announce ~= "none" then self._write("RUN\t" .. tostring(event.suite) .. "\n") end
  elseif kind == "test_started" then
    if not self._live and self._announce == "test" then self._write("RUN\t" .. tostring(event.test) .. "\n") end
  elseif kind == "test_finished" then
    local result = event.result --[[@as hecate.test.Result]]
    self._suite.statuses[event.index] = result.status
    if result.status ~= "passed" then self._problems[#self._problems + 1] = result end
    if self._live then self._write(ansi.REDRAW .. progress_line(self)) end
  elseif kind == "suite_finished" then
    local line = final_line(self, event.summary) .. "\n"
    self._write(self._live and (ansi.REDRAW .. line) or line)
    self._suite = nil
  elseif kind == "run_finished" then
    self:_finish(event.summary --[[@as hecate.test.Summary]])
  end
end

local MAX_RERUN = 5

-- The commands that rerun the failed tests, one per test (the filter is a Lua pattern: the magic characters of the
-- full name are escaped; the quoting is that of a POSIX shell and of PowerShell).
function ConsoleReporter:_write_rerun()
  if self._rerun_command == nil or #self._problems == 0 then return end
  self._write("\nRerun the failed tests:\n")
  for index, result in ipairs(self._problems) do
    if index > MAX_RERUN then
      self._write(("  ... and %d more\n"):format(#self._problems - MAX_RERUN))
      break
    end
    local pattern = "^" .. result.name:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0") .. "$"
    self._write(("  %s --filter='%s'\n"):format(self._rerun_command, (pattern:gsub("'", "'\\''"))))
  end
end

-- The details of every failure and error, then the totals.
function ConsoleReporter:_finish(summary)
  for _, result in ipairs(self._problems) do
    local word = ansi.paint(STATUS_WORD[result.status], STATUS_COLOR[result.status], self._color)
    self._write(("\n%s %s\n"):format(word, result.name))
    if result.location then self._write("  at " .. result.location .. "\n") end
    if result.message then self._write("  " .. result.message:gsub("\n", "\n  ") .. "\n") end
    local trace = result.traceback and result.traceback:match("stack traceback:.*") -- its first line repeats the message
    if trace then
      if not self._full_trace then trace = own_frames(trace) end
      self._write("  " .. trace:gsub("\n", "\n  ") .. "\n")
    end
  end
  self:_write_rerun()
  self._write(("\n%s in %s, %s: %d passed, %d failed, %d errored\n"):format(
    plural(summary.total, "test"), plural(#summary.suites, "suite"), plural(summary.assertions, "assertion"),
    summary.passed, summary.failed, summary.errored))
end

return core.finalise(ConsoleReporter)
