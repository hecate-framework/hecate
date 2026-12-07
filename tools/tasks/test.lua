-- test [name...]: runs the tests of the given packages (default: all) with `hecate test`, the command a project runs in its own
-- CI, started from the sources of this checkout (`packages/cli/bin/hecate.lua`) with the project file at the root
-- (`hecate.project.lua`: module path, stages, timeout). The names only stand for arguments: `tools` is tools/tests,
-- `examples/<name>` the tests of an example (its sources on the module path), `examples/<name>:<file>` one test file of it
-- (`examples/hello:docs_build_test` runs tests/docs_build_test.lua; the name without `.lua`).
local util = require("lib.util")

return {
  description = "run the tests of packages (and `tools`, examples) with `hecate test`",
  run = function(ctx)
    local selected = #ctx.args > 0 and ctx.args or util.list_dir(ctx.root .. "/packages")
    local words = {}
    local problems = {}
    local function add(word) words[#words + 1] = util.quote(word) end
    for _, name in ipairs(selected) do
      local example, only = name:match("^examples/([%w_%-]+)$"), nil
      if not example then example, only = name:match("^examples/([%w_%-]+):([%w_]+)$") end
      local base = name == "tools" and "tools" or example and ("examples/" .. example) or ("packages/" .. name)
      local directory = base .. "/tests"
      if not util.is_dir(ctx.root .. "/" .. directory) then
        if example or name == "tools" or #ctx.args > 0 then problems[#problems + 1] = "no tests directory " .. directory end
      else
        if only then
          if util.exists(ctx.root .. "/" .. directory .. "/" .. only .. ".lua") then add(directory .. "/" .. only .. ".lua")
          else problems[#problems + 1] = "no test file " .. only .. ".lua in " .. directory end
        else add(directory) end
        -- the sources of an example are not on the module path of the project file: each example has its own
        if example then add("--module-path") add(base .. "/src") end
      end
    end
    if #problems > 0 then return { ok = false, problems = problems, count = 0 } end
    -- `sanitize` on macOS: DYLD_* variables do not survive the system shell, so the variables of the sanitizer run are set
    -- on the command.
    local inline = os.getenv("HECATE_SANITIZE_ENV")
    local command = ("%s%s %s test %s"):format(inline and (inline .. " ") or "", util.quote(util.interpreter()),
      util.quote("packages/cli/bin/hecate.lua"), table.concat(words, " "))
    -- the project file is the one of the root: run from there
    command = ("cd %s && %s"):format(util.quote(ctx.root), command)
    if util.is_windows() then command = '"' .. command .. '"' end
    local ok = os.execute(command)
    return { ok = ok == true, problems = ok == true and {} or { "hecate test failed (see its output above)" }, count = #words }
  end,
}
