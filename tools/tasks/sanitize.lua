-- sanitize [package...]: builds the C modules of the named packages (default: json; http has C code too:
-- `sanitize http`) with ASan and UBSan into the rocks tree and runs their tests against it. Linux (GCC or Clang) and macOS
-- (Clang): the interpreter is not instrumented, so the ASan runtime is preloaded (LD_PRELOAD, or
-- DYLD_INSERT_LIBRARIES on macOS). The Rust code is not covered (it is memory-safe outside `unsafe`; the
-- cargo-fuzz targets exercise its boundary).
-- CI applies the rule for security findings (automation.md): `--base <tree>` (pull request) fails only on the findings that
-- the tree of the base branch does not have (it is built and tested only when there are findings); `--report <dir>` (main)
-- writes the findings as a SARIF report for code scanning, and neither fails on them nor prints them. A test that fails
-- without a sanitizer report is an ordinary failure, which fails everywhere.
local util = require("lib.util")
local sanitize = require("lib.sanitize")

local USAGE = "usage: sanitize [package...] [--base <tree> | --report <directory>]"

local function options(args)
  local parsed = { packages = {} }
  local index = 1
  while args[index] do
    local word = args[index]
    if word == "--base" or word == "--report" then
      local key = word:sub(3)
      if not args[index + 1] or parsed.base or parsed.report then return nil end
      parsed[key] = args[index + 1]
      index = index + 2
    elseif word:sub(1, 1) == "-" then
      return nil
    else
      parsed.packages[#parsed.packages + 1] = word
      index = index + 1
    end
  end
  if #parsed.packages == 0 then parsed.packages = { "json" } end
  return parsed
end

local function task(root, words)
  return util.capture(("%s %s %s 2>&1"):format(util.quote(util.interpreter()), util.quote(root .. "/tools/run.lua"), words))
end

-- Builds and tests the packages of one tree under the sanitizers: the build problems, the test failures and the findings.
local function run_tree(root, packages, runtime, darwin)
  local logs = root .. "/.hecate/sanitize"
  util.mkdir(logs)
  -- absolute: a test can start a process in another directory, and `root` can be relative
  if logs:sub(1, 1) ~= "/" then logs = util.capture("pwd"):gsub("%s+$", "") .. "/" .. logs end
  for _, file in ipairs(util.list_dir(logs)) do os.remove(logs .. "/" .. file) end
  local env = sanitize.environment(runtime, darwin, logs .. "/report")
  local builds, failures, built_packages = {}, {}, {}
  for _, package in ipairs(packages) do
    -- a package that the tree does not have is new code: every finding in it is introduced
    if util.is_dir(root .. "/packages/" .. package) then
      built_packages[#built_packages + 1] = package
      local out, built = util.capture(("HECATE_SANITIZE=1 %s %s build-native %s 2>&1"):format(util.quote(util.interpreter()),
        util.quote(root .. "/tools/run.lua"), util.quote(package)))
      if not built then
        builds[#builds + 1] = "sanitized build of " .. package .. " failed:\n" .. out
      else
        local tested, passed = util.capture(("HECATE_SANITIZE_ENV=%s %s %s test %s 2>&1"):format(util.quote(env),
          util.quote(util.interpreter()), util.quote(root .. "/tools/run.lua"), util.quote(package)))
        if not passed then failures[#failures + 1] = "tests of " .. package .. " under the sanitizers failed:\n" .. tested end
      end
    end
  end
  -- The sanitized modules replaced the normal ones in .hecate/rocks: restore them.
  for _, package in ipairs(built_packages) do task(root, "build-native " .. util.quote(package)) end
  local found = {}
  for _, file in ipairs(util.list_dir(logs)) do
    local f = io.open(logs .. "/" .. file, "rb")
    if f then
      for _, finding in ipairs(sanitize.parse(f:read("a"))) do found[#found + 1] = finding end
      f:close()
    end
  end
  return builds, failures, found
end

local function reports(problems, found)
  for _, finding in ipairs(sanitize.introduced({}, found)) do problems[#problems + 1] = finding.report end
  return problems
end

local function outcome(problems)
  return { ok = #problems == 0, problems = problems }
end

return {
  description = "build native modules with ASan/UBSan and run their tests",
  run = function(ctx)
    if util.is_windows() then return { ok = false, problems = { "sanitize runs on Linux and macOS" } } end
    local parsed = options(ctx.args)
    if not parsed then return { ok = false, problems = { USAGE } } end
    local darwin = util.capture("uname -s"):find("Darwin", 1, true) ~= nil
    local cc = os.getenv("CC") or "cc"
    local name = sanitize.runtime_name(darwin)
    local runtime = sanitize.runtime(util.capture(cc .. " -print-file-name=" .. name))
    if not runtime then return { ok = false, problems = { "the AddressSanitizer runtime " .. name .. " was not found for " .. cc } } end

    local builds, failures, found = run_tree(ctx.root, parsed.packages, runtime, darwin)
    if #builds > 0 then return outcome(builds) end

    if parsed.report then
      -- The output of the tests can show what a finding is: it is not printed when there is one.
      if #found == 0 and #failures > 0 then return outcome(failures) end
      util.mkdir(parsed.report)
      local f = assert(io.open(parsed.report .. "/sanitizers.sarif", "wb"))
      f:write(util.json(sanitize.sarif(found)), "\n")
      f:close()
      return { ok = true, problems = {}, output = "sanitize: a report was written for code scanning\n" }
    end
    if #found == 0 then return outcome(failures) end
    if not parsed.base then return outcome(reports(failures, found)) end

    local base_builds, _, base_found = run_tree(parsed.base, parsed.packages, runtime, darwin)
    if #base_builds > 0 then
      return { ok = false, problems = { "the sanitizers report findings, and the base could not be built to compare them" } }
    end
    return outcome(reports({}, sanitize.introduced(base_found, found)))
  end,
}
