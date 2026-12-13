local test = require("hecate.test")
local licences = require("lib.executable_licences")
local T = test.Case("ExecutableLicencesTest")

local FILES = {
  ["/r/LICENSE"] = "Hecate MIT text\n",
  ["/deps/luarocks/COPYING"] = "LuaRocks MIT text\n",
  ["/deps/luv/LICENSE.txt"] = "luv Apache text\n",
  ["/deps/luv/deps/libuv/LICENSE"] = "libuv MIT text\n",
  ["/deps/luv/deps/libuv/LICENSE-extra"] = "libuv extra text\n",
  ["/deps/luafilesystem/LICENSE"] = "lfs MIT text\n",
  ["/deps/lua-digest/LICENSE"] = "digest MIT text\n",
  ["/deps/lua-digest/LICENSE-THIRD-PARTY"] = "digest third-party text\n",
  ["/r/packages/json/csrc/vendor/LICENSE"] = "yyjson MIT text\n",
  ["/r/packages/json/native/LICENSES-rust.md"] = "# Licences of the Rust crates\n",
  ["/lua/include/lua.h"] = "#define X 1\n\n/******\n* Copyright (C) 1994-2026 Lua.org, PUC-Rio.\n*\n* Permission is hereby granted, free of charge\n*******/\n",
}
local function read(path) return FILES[path] end

function T:test_every_component_linked_into_the_executable_has_its_text_in_the_file()
  local text, problems = licences.compose({ root = "/r", deps = "/deps", lua_include = "/lua/include", read = read })
  self:assert_equal(0, #problems, table.concat(problems, "\\n"))
  for _, needle in ipairs({ "Hecate MIT text", "LuaRocks MIT text", "luv Apache text", "libuv MIT text", "libuv extra text", "lfs MIT text",
      "digest MIT text", "digest third-party text", "yyjson MIT text", "Licences of the Rust crates", "Copyright (C) 1994-2026 Lua.org, PUC-Rio." }) do
    self:assert_true(text:find(needle, 1, true) ~= nil, needle)
  end
  -- the Lua text is the licence comment of lua.h, not the whole header
  self:assert_nil(text:find("#define X 1", 1, true))
  -- each component is named, with its licence and where it comes from
  for _, name in ipairs({ "LuaRocks", "luv", "libuv", "luafilesystem", "lua-digest", "yyjson", "Lua" }) do
    self:assert_true(text:find(name, 1, true) ~= nil, name)
  end
end

function T:test_a_missing_licence_file_is_a_problem_not_a_silent_gap()
  local missing = setmetatable({}, { __index = FILES })
  local function read_without(path) if path == "/deps/luv/LICENSE.txt" then return nil end return FILES[path] end
  local _, problems = licences.compose({ root = "/r", deps = "/deps", lua_include = "/lua/include", read = read_without })
  self:assert_equal(1, #problems)
  self:assert_true(problems[1]:find("luv", 1, true) ~= nil and problems[1]:find("LICENSE.txt", 1, true) ~= nil, problems[1])
  self:assert_nil(missing.never)
end

function T:test_a_lua_header_without_the_licence_comment_is_a_problem()
  local function read_bare(path) if path == "/lua/include/lua.h" then return "#define X 1\n" end return FILES[path] end
  local _, problems = licences.compose({ root = "/r", deps = "/deps", lua_include = "/lua/include", read = read_bare })
  self:assert_equal(1, #problems)
  self:assert_true(problems[1]:find("lua.h", 1, true) ~= nil, problems[1])
end

function T:test_the_components_are_named_the_same_as_on_the_public_dependency_page()
  -- every library of the page that the executable links is a section of the file
  local components = require("lib.third_party_components")
  local text = licences.compose({ root = "/r", deps = "/deps", lua_include = "/lua/include", read = read })
  for _, component in ipairs(components) do
    if component.kind == "library" or component.name == "Lua" or component.name == "LuaRocks" then
      self:assert_true(text:find(component.name, 1, true) ~= nil, component.name .. " is on the dependency page but not in the file")
    end
  end
end

return require("hecate.core").finalise(T)
