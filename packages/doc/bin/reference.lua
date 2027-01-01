-- Generates the code reference of the packages into the site sources. Usage:
--   lua packages/doc/bin/reference.lua [--root dir] [--out dir] [--packages a,b,c] [--since version]
-- `root` is the repository root (default: the repository this script is in), `out` the English
-- content root (default `<root>/website/user/en`). Needs `lua-language-server` on the path; without
-- it nothing is written and the exit code is 0 (the caller decides whether that is acceptable:
-- `tools/run.lua gen-reference` reports it as a skip). Exit codes: 0 done or skipped, 1 failed,
-- 2 usage error. This is the bootstrap entry point until `hecate doc` exists (automation.md).
global <const> _VERSION, arg, io, os, package, require, print, pcall, tostring, ipairs, pairs, table
global <const> string

local script = arg[0]:gsub("\\", "/")
local here = script:match("^(.*)/[^/]*$") or "."
for _, package_name in ipairs({ "doc", "core", "reactor", "json", "schema", "openapi", "unicode", "unicode-data" }) do
  local base = here .. "/../../" .. package_name .. "/src/"
  package.path = base .. "?.lua;" .. base .. "?/init.lua;" .. package.path
end
-- Project-local LuaRocks tree of a monorepo checkout (`.hecate/rocks`: luv for the reactor), as in build.lua.
do
  local version = _VERSION:match("%d+%.%d+")
  local tree = here .. "/../../../.hecate/rocks"
  package.path = tree .. "/share/lua/" .. version .. "/?.lua;" .. tree .. "/share/lua/" .. version
    .. "/?/init.lua;" .. package.path
  package.cpath = tree .. "/lib/lua/" .. version .. "/?.so;" .. tree .. "/lib/lua/" .. version
    .. "/?.dll;" .. package.cpath
end

local doc = require("hecate.doc")
local reactor = require("hecate.reactor")
local reference_site = require("hecate.doc.reference_site")

local function usage(stream)
  stream:write("usage: lua reference.lua [--root dir] [--out dir] [--packages a,b,c] [--since version]\n")
end

local options = { root = here .. "/../../.." }
do
  local i = 1
  while i <= #arg do
    local value = arg[i]
    if value == "--root" or value == "--out" or value == "--packages" or value == "--since" then
      if not arg[i + 1] then usage(io.stderr) os.exit(2) end
      if value == "--packages" then
        options.packages = {}
        for name in arg[i + 1]:gmatch("[^,]+") do options.packages[#options.packages + 1] = name end
      else
        options[value:sub(3)] = arg[i + 1]
      end
      i = i + 1
    elseif value == "-h" or value == "--help" then
      usage(io.stdout)
      os.exit(0)
    else
      usage(io.stderr)
      os.exit(2)
    end
    i = i + 1
  end
end
-- The flags keep their short names (`--root`, `--out`); the options of `reference_site.run` are named for what they are.
local luarc = options.root .. "/.luarc.json"
local luarc_file = io.open(luarc, "rb")
if luarc_file then luarc_file:close() end
local run_options = {
  project_dir = options.root,
  -- The configuration of the repository (Lua 5.5 runtime, paths) is given explicitly: the library passes none by default.
  language_server_config_path = luarc_file and luarc or nil,
  locale_dir = options.out or (options.root .. "/website/user/en"),
  file_system = doc.SystemFileSystem(),
  packages = options.packages,
  since = options.since,
}

local ok, report = pcall(reactor.run, reference_site.run, run_options)
if not ok then
  io.stderr:write(tostring(report), "\n")
  os.exit(1)
end
for _, problem in ipairs(report.problems) do io.stderr:write("warning: ", problem, "\n") end
if report.skipped then
  print("hecate.doc: skipped: " .. report.skipped)
  os.exit(0)
end
print(("hecate.doc: %d reference pages for %s"):format(report.pages, table.concat(report.packages, ", ")))
os.exit(0)
