-- check-annotations: LuaLS annotations of the exported symbols in packages/**/src
-- (coding-standards.md "Annotations for the reference", ADR 0018). The rules, and what a text
-- scan can and cannot see, are documented in tools/lib/annotations.lua.
-- Append `-- annotations-ok` to a definition line to accept a justified exception.
-- `--reference <dir>` checks a generated reference instead (`<dir>/<package>/**.md`): every function of a package of
-- the pilot table has its "Complexity" row (ADR 0035, website.yml).
local util = require("lib.util")
local annotations = require("lib.annotations")

-- Pilot table of the complexity block (ADR 0035): the packages whose exported functions must carry
-- `Complexity: time O(...), space O(...)`. Grows until it lists every package; the phase gate checks the
-- others.
local COMPLEXITY_PACKAGES = {
  core = true, migration = true, mysql = true, orm = true, postgresql = true, query = true, redis = true,
  sql = true, sqlite = true,
}

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

local function check_reference(dir)
  local names, problems = {}, {}
  for name in pairs(COMPLEXITY_PACKAGES) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local files = util.walk(dir .. "/" .. name, ".md")
    if #files == 0 then problems[#problems + 1] = ("no generated reference for %s in %s"):format(name, dir) end
    for _, file in ipairs(files) do
      for _, missing in ipairs(annotations.missing_rows(read(file) or "")) do
        problems[#problems + 1] = ("%s: `%s`: no \"Complexity\" row"):format(file, missing)
      end
    end
  end
  return { ok = #problems == 0, problems = problems }
end

return {
  description = "exported symbols of packages/**/src carry LuaLS annotations (@param, @return, @class); "
    .. "nil-for-absence returns are nullable (ADR 0018); the packages of the pilot table also carry the complexity block "
    .. "of every exported function (ADR 0035); `---@async` consistency is not checked yet",
  run = function(ctx)
    if ctx.args[1] == "--reference" and ctx.args[2] then return check_reference(ctx.args[2]) end
    if #ctx.args > 0 then return { ok = false, problems = { "usage: check-annotations [--reference <dir>]" } } end
    local problems = {}
    local pkgs = ctx.root .. "/packages"
    for _, name in ipairs(util.list_dir(pkgs)) do
      for _, file in ipairs(util.walk(("%s/%s/src"):format(pkgs, name), ".lua")) do
        local rel = file:sub(#ctx.root + 2)
        if not rel:find("/internal/", 1, true) then
          local src = read(file)
          if src then
            for _, hit in ipairs(annotations.scan(src, { complexity = COMPLEXITY_PACKAGES[name] == true })) do
              problems[#problems + 1] = ("%s:%d: `%s`: %s"):format(rel, hit.line, hit.name, hit.message)
            end
          end
        end
      end
    end
    return { ok = #problems == 0, problems = problems }
  end,
}
