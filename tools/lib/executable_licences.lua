-- The notices that travel with the `hecate` executable. It links Lua, LuaRocks, luv, libuv, luafilesystem, lua-digest,
-- yyjson and the Rust crates of the JSON encoder statically, and the licences of these components require their notice to
-- accompany a binary distribution. `build-cli` writes the text next to the executable (`THIRD_PARTY_LICENSES.txt`), and
-- `package-cli` puts it, with the licence of Hecate, in every archive and package (OQ-171).
--
-- The texts are the files of the components themselves (cloned by `build-cli`, vendored in the repository, or the licence
-- comment at the end of `lua.h`): nothing is typed by hand here. A file that is missing is a problem, never a silent gap.
local M = {}

M.FILE_NAME = "THIRD_PARTY_LICENSES.txt"

--- The licence comment of `lua.h`: from the line `* Copyright (C) ...` to the closing line of stars.
---@param header string
---@return string?
local function lua_licence(header)
  local start = header:find("\n%* Copyright %(C%)")
  if not start then return nil end
  local text = header:sub(start + 1)
  local stop = text:find("\n%*+/")
  if stop then text = text:sub(1, stop - 1) end
  local lines = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = (line:gsub("^%* ?", "")) end
  return table.concat(lines, "\n")
end

--- The components, with the files that hold their licence (paths relative to the dependencies directory `deps`, to the root
--- of the repository `root`, or the Lua headers).
---@param paths { root: string, deps: string, lua_include: string }
---@return table[]
function M.components(paths)
  return {
    { name = "Hecate", licence = "MIT", url = "https://github.com/hecate-framework/hecate", files = { paths.root .. "/LICENSE" } },
    { name = "Lua", licence = "MIT", url = "https://www.lua.org/", lua_header = paths.lua_include .. "/lua.h" },
    { name = "LuaRocks", licence = "MIT", url = "https://github.com/luarocks/luarocks", files = { paths.deps .. "/luarocks/COPYING" } },
    { name = "luv", licence = "Apache-2.0", url = "https://github.com/luvit/luv", files = { paths.deps .. "/luv/LICENSE.txt" } },
    { name = "libuv", licence = "MIT", url = "https://github.com/libuv/libuv (bundled with luv)",
      files = { paths.deps .. "/luv/deps/libuv/LICENSE", paths.deps .. "/luv/deps/libuv/LICENSE-extra" } },
    { name = "luafilesystem", licence = "MIT", url = "https://github.com/lunarmodules/luafilesystem", files = { paths.deps .. "/luafilesystem/LICENSE" } },
    { name = "lua-digest", licence = "MIT AND BSD-3-Clause", url = "https://github.com/osch/lua-digest",
      files = { paths.deps .. "/lua-digest/LICENSE", paths.deps .. "/lua-digest/LICENSE-THIRD-PARTY" } },
    { name = "yyjson", licence = "MIT", url = "https://github.com/ibireme/yyjson", files = { paths.root .. "/packages/json/csrc/vendor/LICENSE" } },
    { name = "Rust crates of the JSON encoder", licence = "see the table", url = "https://crates.io (Cargo.lock of packages/json/native)",
      files = { paths.root .. "/packages/json/native/LICENSES-rust.md" } },
  }
end

--- The text of the notices file and the problems met while reading the licence files.
---@param spec { root: string, deps: string, lua_include: string, read: fun(path: string): string? }
---@return string text
---@return string[] problems
function M.compose(spec)
  local out = {
    "THIRD-PARTY LICENCES OF THE hecate EXECUTABLE",
    "=============================================",
    "",
    "The `hecate` executable contains the software below, under the licences below. The licence of each component is",
    "reproduced as its authors wrote it. Hecate itself is MIT licensed (first section).",
    "",
  }
  local problems = {}
  for _, component in ipairs(M.components(spec)) do
    out[#out + 1] = ("%s\n%s"):format(component.name, ("-"):rep(#component.name))
    out[#out + 1] = ("Licence: %s. Source: %s"):format(component.licence, component.url)
    out[#out + 1] = ""
    if component.lua_header then
      local header = spec.read(component.lua_header)
      local text = header and lua_licence(header)
      if text then out[#out + 1] = text else problems[#problems + 1] = ("%s: no licence comment found in %s"):format(component.name, component.lua_header) end
    else
      for _, file in ipairs(component.files) do
        local text = spec.read(file)
        if text and text ~= "" then out[#out + 1] = (text:gsub("%s+$", "")) else problems[#problems + 1] = ("%s: cannot read %s"):format(component.name, file) end
        out[#out + 1] = ""
      end
    end
    out[#out + 1] = ""
  end
  return table.concat(out, "\n") .. "\n", problems
end

return M
