-- typecheck: lua-language-server --check with the repository .luarc.json; zero
-- diagnostics. Fails when the language server is not installed (see tools/bootstrap).
local util = require("lib.util")

return {
  description = "LuaLS --check with .luarc.json, zero diagnostics",
  run = function(ctx)
    local probe = util.is_windows() and "where lua-language-server 2>nul" or "command -v lua-language-server"
    local located, found = util.capture(probe)
    if not found then
      -- the copy installed by `setup-luals`
      local local_exe = ctx.root .. "/spikes/luals/bin/lua-language-server" .. (util.is_windows() and ".exe" or "")
      local f = io.open(local_exe, "rb")
      if f then
        f:close()
        located, found = local_exe, true
      end
    end
    if not found then
      return { ok = false, problems = { "lua-language-server not found on PATH; run `lua tools/run.lua setup-luals`" } }
    end
    -- Launch by full path: on Windows LuaLS spawns a child from its own location.
    local exe = located:match("[^\r\n]+") or "lua-language-server"
    local function clean(out, ok) return ok and (out:find("0 problems", 1, true) or out:find("no problems found", 1, true)) end
    local out, ok = util.capture(("%s --check %s --configpath %s --checklevel=Warning 2>&1")
      :format(util.quote(exe), util.quote(ctx.root), util.quote(ctx.root .. "/.luarc.json")))
    if not clean(out, ok) then return { ok = false, problems = { out } } end
    -- The stages of the guide's running example (`examples/bookshelf-*`) are projects of their own: each has a module
    -- `bookshelf` (what `hecate new bookshelf` writes), so in one workspace LuaLS would resolve `require("bookshelf.x")`
    -- to the file of another stage. Each is checked in its own workspace, with the packages of the repository as
    -- libraries (the root workspace ignores them: `.luarc.json`).
    -- LuaLS reads the paths of the configuration from another workspace: they must be absolute.
    local absolute_root = (util.capture((util.is_windows() and "cd /d %s && cd" or "cd %s && pwd"):format(util.quote(ctx.root)))
      :match("[^\r\n]+") or ctx.root):gsub("\\", "/")
    local packages = {}
    for _, name in ipairs(util.list_dir(ctx.root .. "/packages")) do
      if util.is_dir(ctx.root .. "/packages/" .. name .. "/src") then packages[#packages + 1] = absolute_root .. "/packages/" .. name .. "/src" end
    end
    local runtime_path = { "?.lua", "?/init.lua", "src/?.lua", "src/?/init.lua", absolute_root .. "/?.lua", absolute_root .. "/?/init.lua" }
    for _, source in ipairs(packages) do
      runtime_path[#runtime_path + 1] = source .. "/?.lua"
      runtime_path[#runtime_path + 1] = source .. "/?/init.lua"
    end
    local configuration = util.json({
      runtime = { version = "Lua 5.5", path = runtime_path },
      workspace = { library = packages, ignoreDir = { ".hecate", "node_modules", "lua_modules", "docs/dist" }, checkThirdParty = false },
      diagnostics = { severity = { ["undefined-global"] = "Error", ["lowercase-global"] = "Error" } },
      type = { weakNilCheck = false },
    })
    local scratch = ctx.root .. "/.hecate/typecheck"
    util.mkdir(ctx.root .. "/.hecate")
    util.mkdir(scratch)
    local configuration_path = absolute_root .. "/.hecate/typecheck/examples.luarc.json"
    local file = assert(io.open(configuration_path, "wb"))
    file:write(configuration)
    file:close()
    local problems = {}
    for _, name in ipairs(util.list_dir(ctx.root .. "/examples")) do
      if name:match("^bookshelf%-") then
        local project = absolute_root .. "/examples/" .. name
        local result, passed = util.capture(("%s --check %s --configpath %s --checklevel=Warning 2>&1")
          :format(util.quote(exe), util.quote(project), util.quote(configuration_path)))
        if not clean(result, passed) then problems[#problems + 1] = "examples/" .. name .. ":\n" .. result end
      end
    end
    if #problems > 0 then return { ok = false, problems = problems } end
    return { ok = true, problems = {} }
  end,
}
