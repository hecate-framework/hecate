-- Helpers of the `fuzz` task: argument parsing, target lookup and the cargo-fuzz command line.
local util = require("lib.util")

local M = {}

--- Parses `<target> [--seconds n] [--prebuilt <dir>]` or `--build <dir>`; nil when the arguments are invalid.
--- `--build <dir>` compiles every target into `<dir>` and runs nothing; `--prebuilt <dir>` runs a target from a binary
--- that `--build` wrote (no compiler, no cargo), so that CI can build once and fuzz the targets in parallel jobs.
---@param args string[]
---@return {target: string?, seconds: integer, build: string?, prebuilt: string?}?
function M.parse(args)
  ---@type {target: string?, seconds: integer, build: string?, prebuilt: string?}
  local options = { seconds = 60 }
  local i = 1
  while i <= #args do
    local a = args[i]
    if a == "--seconds" then
      local n = math.tointeger(tonumber(args[i + 1]))
      if not n or n < 1 then return nil end
      options.seconds = n
      i = i + 1
    elseif a == "--build" or a == "--prebuilt" then
      local dir = args[i + 1]
      if not dir or dir == "" or dir:sub(1, 2) == "--" then return nil end
      if a == "--build" then options.build = dir else options.prebuilt = dir end
      i = i + 1
    elseif not options.target and a:sub(1, 2) ~= "--" then
      options.target = a
    else
      return nil
    end
    i = i + 1
  end
  if options.build then
    if options.target or options.prebuilt then return nil end
  elseif not options.target then
    return nil
  end
  return options
end

--- Finds a target by name.
---@param targets {package: string, name: string, kind?: "c"|"rust"}[]
---@param name string
---@return {package: string, name: string, kind?: "c"|"rust"}?
function M.find(targets, name)
  for _, t in ipairs(targets) do
    if t.name == name then return t end
  end
  return nil
end

--- Command line that fuzzes one target for a bounded time (coding-standards.md; packages/net/native/fuzz/README.md).
---@param crate string directory of the Rust crate
---@param name string
---@param seconds integer
---@return string
function M.command(crate, name, seconds)
  return ("cd %s && cargo +nightly fuzz run %s -- -max_total_time=%d"):format(util.quote(crate), name, seconds)
end

--- Command line that builds every fuzz target of a Rust crate (the same instrumented build that `fuzz run` makes).
---@param crate string directory of the Rust crate
---@return string
function M.build_command(crate)
  return ("cd %s && cargo +nightly fuzz build"):format(util.quote(crate))
end

--- Command line that runs a fuzzer binary that was built beforehand, for a bounded time. `seeds` is an optional
--- read-only corpus directory; findings grow `corpus`; a crash is written to `artifacts`.
---@param spec {binary: string, corpus: string, seeds?: string, artifacts: string}
---@param seconds integer
---@return string
function M.run_command(spec, seconds)
  local q = util.quote
  return ("%s %s %s-artifact_prefix=%s/ -max_total_time=%d"):format(q(spec.binary), q(spec.corpus),
    spec.seeds and (q(spec.seeds) .. " ") or "", q(spec.artifacts), seconds)
end

--- Command line that compiles one C libFuzzer target (clang with the fuzzer, AddressSanitizer and UndefinedBehaviorSanitizer
--- runtimes), linked against the static Lua library: the harness includes the module's own source.
---@param spec {cc: string, include: string, lib: string, source: string, binary: string, extra?: string[]}
---@return string
function M.c_build_command(spec)
  local q = util.quote
  -- Further sources compiled and linked with the target (a vendored library that cannot share one translation unit).
  local extra = {}
  for _, path in ipairs(spec.extra or {}) do extra[#extra + 1] = q(path) end
  local sources = table.concat({ q(spec.source), table.unpack(extra) }, " ")
  return ("%s -std=c11 -O1 -g -fno-omit-frame-pointer -fsanitize=fuzzer,address,undefined -I%s -o %s %s %s -lm -ldl"):format(
    spec.cc, q(spec.include), q(spec.binary), sources, q(spec.lib))
end

--- Command line that builds and runs one C libFuzzer target (clang with the fuzzer, AddressSanitizer and
--- UndefinedBehaviorSanitizer runtimes), linked against the static Lua library: the harness includes the module's
--- own source. `seeds` is read-only input; findings of the run grow `corpus`; a crash is written to `artifacts`.
---@param spec {cc: string, include: string, lib: string, source: string, binary: string, corpus: string, seeds: string, artifacts: string, extra?: string[]}
---@param seconds integer
---@return string
function M.c_command(spec, seconds)
  return M.c_build_command(spec) .. " && " .. M.run_command(spec, seconds)
end

--- The last `count` lines of a report: a fuzzer prints a line per new input, and the verdict (the crash, its
--- stack trace and the path of the input that reproduces it) is at the end.
---@param text string
---@param count integer
---@return string
function M.tail(text, count)
  local lines = {}
  for line in text:gmatch("[^\r\n]+") do lines[#lines + 1] = line end
  if #lines <= count then return table.concat(lines, "\n") end
  return ("... (%d earlier lines omitted)\n"):format(#lines - count) .. table.concat(lines, "\n", #lines - count + 1)
end

return M
