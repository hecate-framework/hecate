-- fuzz <target> [--seconds n] [--prebuilt <dir>]: runs one libFuzzer target for a bounded time. `fuzz --build <dir>` compiles every
-- target into <dir> and runs nothing; `--prebuilt <dir>` runs a target from such a binary (CI builds once, then fuzzes in parallel
-- jobs). With `--prebuilt`, CI applies the rule for security findings (automation.md): `--base <dir>` (pull request) fails only
-- on the inputs that the binaries of the base pass on; `--report <dir>` (main) writes a failure as a SARIF report for code
-- scanning, and neither fails nor prints it. `fuzz --list` prints the targets. Linux only
-- (libFuzzer with the sanitizers, and the cloud and CI images that have clang's runtime).
-- Rust targets (cargo-fuzz, nightly toolchain) live in packages/<name>/native/fuzz/fuzz_targets/<target>.rs;
-- C targets (clang with libFuzzer, ASan and UBSan; needs the Lua headers and liblua.a: LUA_INC and LUA_LIB, or next
-- to the interpreter or in the bootstrapped toolchain) in packages/<name>/csrc/fuzz/<target>.c, with their seed inputs
-- in the `seeds` directory beside them; `extra_sources.txt` lists further sources to link.
local util = require("lib.util")
local fuzz = require("lib.fuzz")

local function targets(root)
  local found = {}
  for _, path in ipairs(util.walk(root .. "/packages", ".rs")) do
    local package, name = path:match("/packages/([^/]+)/native/fuzz/fuzz_targets/([^/]+)%.rs$")
    if package then found[#found + 1] = { package = package, name = name, kind = "rust" } end
  end
  for _, path in ipairs(util.walk(root .. "/packages", ".c")) do
    local package, name = path:match("/packages/([^/]+)/csrc/fuzz/([^/]+)%.c$")
    if package then found[#found + 1] = { package = package, name = name, kind = "c" } end
  end
  table.sort(found, function(a, b) return a.package .. a.name < b.package .. b.name end)
  return found
end

-- The directory holding `file` among the candidates, nil when none does.
local function locate(file, candidates)
  for _, dir in ipairs(candidates) do
    if dir ~= "" and util.exists(dir .. "/" .. file) then return dir end
  end
  return nil
end

-- The compile step of a C target: where its sources, seeds and work directory are, and the command that builds it.
local function c_plan(ctx, target, binary)
  local toolchain = ctx.root .. "/.hecate/toolchain"
  local exe = util.interpreter():gsub("\\", "/")
  if not exe:find("/", 1, true) then exe = util.capture("command -v " .. util.quote(exe)):gsub("%s+$", "") end
  local prefix = exe:match("^(.*)/bin/[^/]*$")
  local include = locate("lua.h", { os.getenv("LUA_INC") or "", toolchain .. "/include", prefix and prefix .. "/include" or "" })
  local libdir = locate("liblua.a", { os.getenv("LUA_LIB") or "", toolchain .. "/lib", prefix and prefix .. "/lib" or "" })
  if not include or not libdir then
    return nil, "lua.h or liblua.a not found: set LUA_INC and LUA_LIB to the Lua include and library directories"
  end
  local package_dir = ctx.root .. "/packages/" .. target.package .. "/csrc/fuzz"
  -- `extra_sources.txt` beside the targets: one source per line, relative to the package, compiled with every target.
  local extra = {}
  local list = io.open(package_dir .. "/extra_sources.txt", "rb")
  if list then
    for line in list:read("a"):gmatch("[^\r\n]+") do extra[#extra + 1] = ctx.root .. "/packages/" .. target.package .. "/" .. line end
    list:close()
  end
  return {
    package_dir = package_dir,
    build = fuzz.c_build_command({
      cc = os.getenv("CC") or "clang", include = include, lib = libdir .. "/liblua.a", source = package_dir .. "/" .. target.name .. ".c",
      binary = binary, extra = extra,
    }),
  }
end

local function fail(target, what, out)
  return { ok = false, problems = { what .. " " .. target.name .. " (last 80 lines):\n" .. fuzz.tail(out, 80) } }
end

-- Compiles one target into `binary`.
local function build_one(ctx, target, binary)
  if target.kind == "c" then
    local plan, problem = c_plan(ctx, target, binary)
    if not plan then return { ok = false, problems = { problem } } end
    local out, ok = util.capture(plan.build .. " 2>&1")
    if not ok then return fail(target, "building", out) end
    return { ok = true, problems = {} }
  end
  local crate = ctx.root .. "/packages/" .. target.package .. "/native"
  local out, ok = util.capture(fuzz.build_command(crate) .. " 2>&1")
  if not ok then return fail(target, "building", out) end
  -- cargo-fuzz writes `fuzz/target/<triple>/release/<name>`.
  local built = util.capture(("ls -1 %s/fuzz/target/*/release/%s 2>/dev/null | head -n 1"):format(util.quote(crate), target.name)):gsub("%s+$", "")
  if built == "" or not util.exists(built) then return fail(target, "no binary was built for", out) end
  local _, copied = util.capture(("cp %s %s 2>&1"):format(util.quote(built), util.quote(binary)))
  if not copied then return fail(target, "could not copy the binary of", built) end
  return { ok = true, problems = {} }
end

local function source_of(target)
  local path = target.kind == "c" and "/csrc/fuzz/" .. target.name .. ".c" or "/native/fuzz/fuzz_targets/" .. target.name .. ".rs"
  return "packages/" .. target.package .. path
end

local function read(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("a")
  f:close()
  return s
end

local function passes(command)
  local _, ok = util.capture(command .. " 2>&1")
  return ok
end

-- A failing run of a pull request: only the inputs that the base passes on fail it; the others are deleted unprinted, so that
-- no artefact holds them. A target that the base does not have is new code: every input counts.
local function judge(target, spec, inputs, out, base)
  local base_binary = base .. "/" .. target.name
  if util.exists(base_binary) then
    os.execute("chmod +x " .. util.quote(base_binary))
    local introduced = fuzz.introduced(inputs, function(name)
      return passes(fuzz.replay_command(base_binary, spec.artifacts .. "/" .. name))
    end, passes(fuzz.probe_command(base_binary)))
    local kept = {}
    for _, name in ipairs(introduced) do kept[name] = true end
    for _, name in ipairs(inputs) do
      if not kept[name] then os.remove(spec.artifacts .. "/" .. name) end
    end
    if #introduced == 0 then return { ok = true, problems = {} } end
  end
  return fail(target, "fuzzing found a failure that the pull request introduces:", out)
end

-- A failing run of main: the failure goes to code scanning and nowhere else.
local function report(target, spec, inputs, out, directory)
  local found = {}
  for _, name in ipairs(inputs) do
    found[#found + 1] = { name = name, bytes = read(spec.artifacts .. "/" .. name) }
    os.remove(spec.artifacts .. "/" .. name)
  end
  util.mkdir(directory)
  local f = assert(io.open(directory .. "/" .. target.name .. ".sarif", "wb"))
  f:write(util.json(fuzz.sarif({ target = target.name, source = source_of(target), log = out, inputs = found })), "\n")
  f:close()
  return { ok = true, problems = {}, output = "fuzz: a report was written for code scanning\n" }
end

-- Runs a binary that `--build` wrote, for a bounded time, with the corpus and the artifacts of the target.
local function run_prebuilt(ctx, target, binary, options)
  if not util.exists(binary) then
    return { ok = false, problems = { "no prebuilt binary for " .. target.name .. " at " .. binary .. ": run `fuzz --build <dir>` first" } }
  end
  local spec = { binary = binary, artifacts = "" }
  if target.kind == "c" then
    local package_dir = ctx.root .. "/packages/" .. target.package .. "/csrc/fuzz"
    spec.corpus = ("%s/.hecate/fuzz/%s/corpus"):format(ctx.root, target.name)
    spec.seeds = package_dir .. "/seeds"
    spec.artifacts = package_dir .. "/artifacts"
  else
    local fuzz_dir = ctx.root .. "/packages/" .. target.package .. "/native/fuzz"
    spec.corpus = ("%s/corpus/%s"):format(fuzz_dir, target.name)
    spec.artifacts = ("%s/artifacts/%s"):format(fuzz_dir, target.name)
  end
  util.mkdir(spec.corpus)
  util.mkdir(spec.artifacts)
  os.execute("chmod +x " .. util.quote(binary)) -- an artifact download drops the permission bits
  local before = util.list_dir(spec.artifacts)
  local out, ok = util.capture(fuzz.run_command(spec, options.seconds) .. " 2>&1")
  if ok then return { ok = true, problems = {} } end
  local inputs = fuzz.new_inputs(before, util.list_dir(spec.artifacts))
  if #inputs > 0 and options.report then return report(target, spec, inputs, out, options.report) end
  -- Without a failing input there is no finding to report, and it fails everywhere. Off pull requests the output is not
  -- printed even so: a sanitizer can report without the fuzzer writing an input.
  if options.report then
    return { ok = false, problems = { "fuzzing " .. target.name .. " failed without a failing input, or did not run; the output "
      .. "is not printed (automation.md, \"Security findings\"): run the fuzz task locally" } }
  end
  if #inputs > 0 and options.base then return judge(target, spec, inputs, out, options.base) end
  return fail(target, "fuzzing found a failure or did not run:", out)
end

local USAGE = "usage: fuzz <target> [--seconds n] [--prebuilt <dir> [--base <dir> | --report <dir>]] | fuzz --build <dir> | fuzz --list"

return {
  description = "run a libFuzzer target for a bounded time, or build them all (--list shows the targets)",
  run = function(ctx)
    local all = targets(ctx.root)
    if ctx.args[1] == "--list" then
      for _, t in ipairs(all) do print(t.package .. " " .. t.name) end
      return { ok = true, problems = {} }
    end
    local options = fuzz.parse(ctx.args)
    if not options then return { ok = false, problems = { USAGE } } end
    if options.build then
      util.mkdir(options.build)
      for _, target in ipairs(all) do
        local result = build_one(ctx, target, options.build .. "/" .. target.name)
        if not result.ok then return result end
      end
      return { ok = true, problems = {} }
    end
    local target = fuzz.find(all, options.target)
    if not target then return { ok = false, problems = { "unknown fuzz target: " .. options.target } } end
    if options.prebuilt then return run_prebuilt(ctx, target, options.prebuilt .. "/" .. target.name, options) end
    if target.kind == "c" then
      -- Build, then run (the same two steps as `--build` and `--prebuilt`, with the work directory of the target).
      local work = ("%s/.hecate/fuzz/%s"):format(ctx.root, target.name)
      util.mkdir(work)
      local built = build_one(ctx, target, work .. "/fuzzer")
      if not built.ok then return built end
      return run_prebuilt(ctx, target, work .. "/fuzzer", options)
    end
    local out, ok = util.capture(fuzz.command(ctx.root .. "/packages/" .. target.package .. "/native", target.name,
      options.seconds) .. " 2>&1")
    if not ok then return fail(target, "fuzzing found a failure or did not run:", out) end
    return { ok = true, problems = {} }
  end,
}
