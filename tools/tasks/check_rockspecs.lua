-- check-rockspecs: runs `luarocks lint` on every package rockspec and checks that each
-- declared hecate-* dependency is an existing package, constrained at most by a lower bound (ADR 0032), and the
-- `build.modules` lists every Lua file of `src/` (OQ-46), `build.install.lua` every other file of `src/`, and the
-- licence is the one of the package (MIT, Unicode-3.0 for the data rock).
local util = require("lib.util")
local rockspec = require("lib.rockspec")
local package_kind = require("lib.package_kind")

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

return {
  description = "luarocks lint on every rockspec; dependencies name existing packages",
  run = function(ctx)
    local problems = {}
    local pkgs = ctx.root .. "/packages"
    local known = {}
    local names = package_kind.rocks(ctx.root) -- a package of another kind has no rockspec
    for _, name in ipairs(names) do known[name == "hecate" and "hecate" or "hecate-" .. name] = true end
    for _, name in ipairs(names) do
      local rock = name == "hecate" and "hecate" or "hecate-" .. name
      local path = ("%s/%s/%s-scm-1.rockspec"):format(pkgs, name, rock)
      local text = read(path)
      if text then
        local out, ok = util.capture(("luarocks lint %s 2>&1"):format(util.quote(path)))
        if not ok then problems[#problems + 1] = ("%s: luarocks lint: %s"):format(rock, out) end
        for _, problem in ipairs(rockspec.constraint_problems(rock, text)) do problems[#problems + 1] = problem end
        for _, problem in ipairs(rockspec.summary_problems(rock, text)) do problems[#problems + 1] = problem end
        local files = {}
        local prefix = ("%s/%s/"):format(pkgs, name)
        for _, f in ipairs(util.walk(prefix .. "src", ".lua")) do files[#files + 1] = f:gsub("\\", "/"):sub(#prefix + 1) end
        for _, problem in ipairs(rockspec.module_problems(rock, text, files)) do problems[#problems + 1] = problem end
        local everything = {}
        for _, f in ipairs(util.walk(prefix .. "src", "")) do everything[#everything + 1] = f:gsub("\\", "/"):sub(#prefix + 1) end
        for _, problem in ipairs(rockspec.data_problems(rock, text, everything)) do problems[#problems + 1] = problem end
        for _, problem in ipairs(rockspec.licence_page_problems(name, util.exists(prefix .. "native/Cargo.toml"),
          util.exists(prefix .. "native/LICENSES-rust.md"))) do problems[#problems + 1] = problem end
        local license = text:match('\n  license = "([^"]+)"')
        if license ~= rockspec.license(name) then
          problems[#problems + 1] = ("%s: license is %s, expected %s"):format(rock, tostring(license), rockspec.license(name))
        end
        for _, dependency in ipairs(rockspec.missing_external(name, text)) do
          problems[#problems + 1] = ("%s: dependency \"%s\" is missing (run gen-rockspecs; see rockspec.external)"):format(rock, dependency)
        end
        for dep in text:gmatch('"(hecate[%w-]*)[^"]*"') do
          if not known[dep] then problems[#problems + 1] = ("%s: unknown dependency %s"):format(rock, dep) end
        end
      end
    end
    return { ok = #problems == 0, problems = problems }
  end,
}
