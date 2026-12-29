-- Helpers of the `fuzz` task: argument parsing, target lookup and the cargo-fuzz command line.
local util = require("lib.util")
local sha512 = require("lib.sha512")

local M = {}

-- The options that take a directory, and the field that holds it.
local DIRECTORIES = { ["--build"] = "build", ["--prebuilt"] = "prebuilt", ["--base"] = "base", ["--report"] = "report" }

--- Parses `<target> [--seconds n] [--prebuilt <dir> [--base <dir> | --report <dir>]]` or `--build <dir>`; nil when the arguments are invalid.
--- `--build <dir>` compiles every target into `<dir>` and runs nothing; `--prebuilt <dir>` runs a target from a binary
--- that `--build` wrote (no compiler, no cargo), so that CI can build once and fuzz the targets in parallel jobs.
--- `--base <dir>` holds the binaries of the base of a pull request; `--report <dir>` receives the report of a failure for
--- code scanning (automation.md, "Security findings"). Both need `--prebuilt`.
---@param args string[]
---@return {target: string?, seconds: integer, build: string?, prebuilt: string?, base: string?, report: string?}?
function M.parse(args)
  ---@type {target: string?, seconds: integer, build: string?, prebuilt: string?, base: string?, report: string?}
  local options = { seconds = 60 }
  local i = 1
  while i <= #args do
    local a = args[i]
    if a == "--seconds" then
      local n = math.tointeger(tonumber(args[i + 1]))
      if not n or n < 1 then return nil end
      options.seconds = n
      i = i + 1
    elseif DIRECTORIES[a] then
      local dir = args[i + 1]
      if not dir or dir == "" or dir:sub(1, 2) == "--" then return nil end
      rawset(options, DIRECTORIES[a], dir)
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
  if (options.base or options.report) and not options.prebuilt then return nil end
  if options.base and options.report then return nil end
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

-- UndefinedBehaviorSanitizer prints and goes on by default, and the run would pass. Set when the fuzzer runs, not when it is
-- built, so that a binary of the base of a pull request behaves like that of the pull request.
local UBSAN = "UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 "

--- Command line that runs a fuzzer binary that was built beforehand, for a bounded time. `seeds` is an optional
--- read-only corpus directory; findings grow `corpus`; a crash is written to `artifacts`.
---@param spec {binary: string, corpus: string, seeds?: string, artifacts: string}
---@param seconds integer
---@return string
function M.run_command(spec, seconds)
  local q = util.quote
  return (UBSAN .. "%s %s %s-artifact_prefix=%s/ -max_total_time=%d"):format(q(spec.binary), q(spec.corpus),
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

--- The inputs that a run wrote: the names of `after` that `before` does not have.
---@param before string[]
---@param after string[]
---@return string[]
function M.new_inputs(before, after)
  local known, new = {}, {}
  for _, name in ipairs(before) do known[name] = true end
  for _, name in ipairs(after) do
    if not known[name] then new[#new + 1] = name end
  end
  return new
end

--- The failing inputs that a pull request introduces: those on which the fuzzer of the base passes. A fuzzer of the base
--- that cannot run at all says nothing about any input: every one counts.
---@param inputs string[]
---@param base_passes fun(name: string): boolean
---@param base_runs boolean whether the fuzzer of the base passes on the empty input
---@return string[]
function M.introduced(inputs, base_passes, base_runs)
  if not base_runs then return { table.unpack(inputs) } end
  local introduced = {}
  for _, name in ipairs(inputs) do
    if base_passes(name) then introduced[#introduced + 1] = name end
  end
  return introduced
end

--- Command line that runs a fuzzer once on one input.
---@param binary string
---@param input string
---@return string
function M.replay_command(binary, input)
  return (UBSAN .. "%s %s"):format(util.quote(binary), util.quote(input))
end

--- Command line that runs a fuzzer on the empty input only, which shows that the binary can run.
---@param binary string
---@return string
function M.probe_command(binary)
  return (UBSAN .. "%s -runs=0"):format(util.quote(binary))
end

--- The largest input that a report carries, in bytes.
M.INPUT_LIMIT = 16384

--- The report of the failures of one target, as code scanning shows it to the maintainers: one error per input, with the
--- input in base64 and the end of the log of the fuzzer.
---@param spec {target: string, source: string, log: string, inputs: {name: string, bytes: string}[]}
---@return table sarif
function M.sarif(spec)
  local rule = "fuzz/" .. spec.target
  -- The fuzzer can print the bytes of an input: the report must stay valid UTF-8.
  local log = M.tail(spec.log, 40):gsub("[\128-\255]", "?")
  local results = util.array({})
  for _, input in ipairs(spec.inputs) do
    local content = #input.bytes <= M.INPUT_LIMIT and ("Input (base64): " .. sha512.base64(input.bytes))
      or ("The input is too large for this report (%d bytes): reproduce it with the fuzz task."):format(#input.bytes)
    results[#results + 1] = {
      ruleId = rule,
      level = "error",
      message = { text = ("The fuzz target %s fails on %s. %s\n%s"):format(spec.target, input.name, content, log) },
      locations = util.array({ { physicalLocation = {
        artifactLocation = { uri = spec.source }, region = { startLine = 1 },
      } } }),
      partialFingerprints = { primaryLocationLineHash = spec.target .. " " .. input.name },
    }
  end
  return {
    ["$schema"] = "https://json.schemastore.org/sarif-2.1.0.json",
    version = "2.1.0",
    runs = util.array({ {
      tool = { driver = { name = "libFuzzer", rules = util.array({ {
        id = rule, shortDescription = { text = "A fuzz target fails" }, defaultConfiguration = { level = "error" },
      } }) } },
      results = results,
    } }),
  }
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
