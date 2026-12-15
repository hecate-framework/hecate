-- The direct dependencies that no rockspec, `VENDORED.md` or `Cargo.lock` declares: the language, the tools and the C
-- libraries that the `hecate` executable embeds, and the fonts. They are listed here once, with the licence of each, and
-- `gen-third-party-page` fails when something the repository pins or ships is missing from this list (see
-- `third_party.check_components`): a pin in `tools/tasks/build_cli.lua` (url and tag), a font family under a `fonts/`
-- directory. Everything else on the public page is read from the files that declare it.
--
-- `kind`: "language", "tool", "library" (C or Lua code linked into the `hecate` executable) or "font".
-- `pin` (optional): the `url` and `tag` that `build_cli.lua` must still carry; a bump there makes the check fail until
-- this list is updated.
return {
  { name = "Lua", kind = "language", version = "5.5", licence = "MIT", url = "https://www.lua.org/",
    used_by = "every package; embedded in the `hecate` executable" },
  { name = "LuaRocks", kind = "tool", version = "3.13.0", licence = "MIT", url = "https://github.com/luarocks/luarocks",
    pin = { url = "https://github.com/luarocks/luarocks", tag = "v3.13.0" },
    used_by = "`hecate install` (embedded in the `hecate` executable)" },
  { name = "luv", kind = "library", version = "1.53.0-1", licence = "Apache-2.0", url = "https://github.com/luvit/luv",
    pin = { url = "https://github.com/luvit/luv", tag = "1.53.0-1" },
    used_by = "`hecate-reactor` (a rock) and the `hecate` executable" },
  { name = "libuv", kind = "library", version = "1.53 (bundled with luv)", licence = "MIT", url = "https://github.com/libuv/libuv",
    used_by = "behind luv: the event loop, sockets, files and processes" },
  { name = "luafilesystem", kind = "library", version = "1.9.0", licence = "MIT", url = "https://github.com/lunarmodules/luafilesystem",
    pin = { url = "https://github.com/lunarmodules/luafilesystem", tag = "v1_9_0" },
    used_by = "LuaRocks inside the `hecate` executable" },
  { name = "lua-digest", kind = "library", version = "0.0.1", licence = "MIT AND BSD-3-Clause", url = "https://github.com/osch/lua-digest",
    pin = { url = "https://github.com/osch/lua-digest", tag = "v0.0.1" },
    used_by = "`hecate.cli`: SHA-256 of the lockfile (ADR 0028)" },
  { name = "STIX Two Text", kind = "font", family = "stix-two-text", version = "Fontsource 5.3.0", licence = "SIL Open Font License 1.1",
    url = "https://github.com/stipub/stixfonts", used_by = "the documentation theme" },
  { name = "Fira Sans", kind = "font", family = "fira-sans", version = "Fontsource 5.3.0", licence = "SIL Open Font License 1.1",
    url = "https://github.com/mozilla/Fira", used_by = "the documentation theme" },
  { name = "Fira Code", kind = "font", family = "fira-code", version = "Fontsource 5.3.0", licence = "SIL Open Font License 1.1",
    url = "https://github.com/tonsky/FiraCode", used_by = "the documentation theme" },
  { name = "Inter", kind = "font", family = "inter", version = "Fontsource 5.3.0", licence = "SIL Open Font License 1.1",
    url = "https://github.com/rsms/inter", used_by = "the documentation of the `hello` example" },
}
