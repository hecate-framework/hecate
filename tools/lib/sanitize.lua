-- Helpers of the `sanitize` task: compiler flags and runtime environment of ASan/UBSan builds.
local util = require("lib.util")

local M = {}

-- Characters of a report that go into an alert.
M.REPORT_LIMIT = 4000

--- Compiler flags of a sanitizer build (the C modules, coding-standards.md "C code"). Undefined behaviour
--- traps instead of calling the UBSan runtime: only the ASan runtime is preloaded into the (uninstrumented)
--- interpreter, and Clang's ASan runtime does not export the UBSan handlers.
---@return string
function M.cflags()
  return "-fsanitize=address,undefined -fsanitize-undefined-trap-on-error -fno-omit-frame-pointer -g -O1"
end

--- File name of the AddressSanitizer runtime to preload: a shared object on Linux, a dynamic library of the
--- Clang runtime on macOS (Apple's compiler driver is Clang, whatever `CC` says).
---@param darwin boolean
---@return string
function M.runtime_name(darwin)
  return darwin and "libclang_rt.asan_osx_dynamic.dylib" or "libasan.so"
end

--- Returns the runtime library to preload for an uninstrumented interpreter, from `cc -print-file-name`
--- output; nil when the compiler did not find it (it echoes the bare name back).
---@param printed string
---@return string?
function M.runtime(printed)
  printed = printed:gsub("%s+$", "")
  if printed == "" or not printed:find("/", 1, true) then return nil end
  return printed
end

--- Environment prefix of a command run under the sanitizers: the interpreter is not instrumented, so the
--- runtime is preloaded (`LD_PRELOAD`, `DYLD_INSERT_LIBRARIES` on macOS), and leaks of the interpreter itself
--- are not reported. The prefix is set on the command itself, not exported by a shell: macOS drops
--- `DYLD_*` variables when a protected system binary such as `/bin/sh` starts a program. `strip_env=0` keeps the
--- preload in the environment of the interpreter: AddressSanitizer removes it by default, so the workers that
--- `hecate test` spawns would start without the runtime ("Interceptors are not working"). Undefined behaviour
--- traps (`cflags`): `handle_sigill` and `handle_sigtrap` (arm64) make AddressSanitizer report the trap. With
--- `log`, each process that reports writes to `<log>.<pid>`, which tells a sanitizer finding from a test failure.
---@param runtime string
---@param darwin? boolean
---@param log? string
---@return string
function M.environment(runtime, darwin, log)
  local preload = darwin and "DYLD_INSERT_LIBRARIES" or "LD_PRELOAD"
  local options = "detect_leaks=0:abort_on_error=0:strip_env=0:handle_sigill=1:handle_sigtrap=1"
  if log then options = options .. ":log_path=" .. log end
  return ("%s=%s ASAN_OPTIONS=%s UBSAN_OPTIONS=print_stacktrace=1:halt_on_error=1"):format(preload, runtime, options)
end

---@class hecate.tools.SanitizerFinding
---@field kind string      what was detected (`heap-buffer-overflow`, `SEGV`, `ILL` for undefined behaviour)
---@field symbol string    function of the first frame of the project, else of the first frame outside the runtime
---@field path? string     source file of that frame, from `packages/`, when the symboliser gives it
---@field line? integer
---@field report string    the report of the sanitizer

-- A frame of a stack trace: its function, and its source file and line when the symboliser knows them.
local function frame(text)
  local rest = text:match("^%s*#%d+%s+0x%x+%s+in%s+(.+)$")
  if not rest then return nil end
  local symbol = rest:match("^([^%s+]+)")
  local path, line = rest:match("%s(/?[^%s%(]+%.[ch]p?p?):(%d+)")
  if path then path = path:match("(packages/.+)$") end
  return symbol, path, path and tonumber(line)
end

local function runtime_frame(symbol)
  return symbol:find("^__asan") or symbol:find("^__interceptor") or symbol:find("^__sanitizer") or symbol:find("^wrap_")
    or symbol == "memcpy" or symbol == "memmove" or symbol == "memset" or symbol == "strlen"
end

-- The place of a finding: the frames of the first stack only (the later ones say where the memory was allocated or freed).
local function place(report)
  local symbol, started = nil, false
  for text in report:gmatch("[^\n]*") do
    local name, path, line = frame(text)
    if name then
      started = true
      if path then return name, path, line end
      if not symbol and not runtime_frame(name) then symbol = name end
    elseif started then
      break
    end
  end
  return symbol or "?"
end

--- The findings of the reports that AddressSanitizer wrote.
---@param text string
---@return hecate.tools.SanitizerFinding[]
function M.parse(text)
  local starts = {}
  local from = 1
  while true do
    local at = text:find("ERROR: AddressSanitizer: ", from, true)
    if not at then break end
    starts[#starts + 1] = at
    from = at + 1
  end
  local found = {}
  for index, at in ipairs(starts) do
    local report = text:sub(at, (starts[index + 1] or #text + 1) - 1)
    local symbol, path, line = place(report)
    found[#found + 1] = {
      kind = report:match("^ERROR: AddressSanitizer: ([%w_%-]+)") or "?",
      symbol = symbol, path = path, line = line, report = report,
    }
  end
  return found
end

-- What identifies a finding from one tree to another: not the addresses, nor the line, which an edit moves.
local function identity(finding)
  return finding.kind .. " " .. finding.symbol
end

--- The findings of `head` that `base` does not have, one of each. A finding without a function (no symboliser) cannot be
--- told from another of its kind: it is never taken for one of the base.
---@param base hecate.tools.SanitizerFinding[]
---@param head hecate.tools.SanitizerFinding[]
---@return hecate.tools.SanitizerFinding[]
function M.introduced(base, head)
  local seen = {}
  for _, finding in ipairs(base) do
    if finding.symbol ~= "?" then seen[identity(finding)] = true end
  end
  local new = {}
  for _, finding in ipairs(head) do
    if not seen[identity(finding)] then
      seen[identity(finding)] = true
      new[#new + 1] = finding
    end
  end
  return new
end

--- The SARIF report for code scanning. Without a finding it is empty, which closes the alerts of earlier runs.
---@param found hecate.tools.SanitizerFinding[]
---@return table sarif
function M.sarif(found)
  local rules, results, known = util.array({}), util.array({}), {}
  for _, finding in ipairs(M.introduced({}, found)) do
    local rule = "sanitizer/" .. finding.kind
    if not known[rule] then
      known[rule] = true
      rules[#rules + 1] = {
        id = rule, shortDescription = { text = "A sanitizer reports " .. finding.kind },
        defaultConfiguration = { level = "error" },
      }
    end
    results[#results + 1] = {
      ruleId = rule,
      level = "error",
      -- the report can hold bytes of the memory it describes: it must stay valid UTF-8
      message = { text = (finding.report:sub(1, M.REPORT_LIMIT):gsub("[\128-\255]", "?")) },
      locations = util.array({ { physicalLocation = {
        artifactLocation = { uri = finding.path or ".github/workflows/native.yml" },
        region = { startLine = finding.line or 1 },
      } } }),
      partialFingerprints = { primaryLocationLineHash = identity(finding) },
    }
  end
  return {
    ["$schema"] = "https://json.schemastore.org/sarif-2.1.0.json",
    version = "2.1.0",
    runs = util.array({ { tool = { driver = { name = "sanitizers", rules = rules } }, results = results } }),
  }
end

return M
