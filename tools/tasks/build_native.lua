-- build-native [package]: builds the native modules of a package (default: net) and installs them in
-- the project-local tree `.hecate/rocks`, where the test harness and the bootstrap look for native
-- modules. `net` is Rust (ADR 0021, needs a Rust toolchain); `json` is both: C (ADR 0020: yyjson
-- binding, needs a C compiler and the Lua headers: LUA_INC, or next to the interpreter, or /usr/include)
-- and Rust (ADR 0021: the encoder); `doc` is Rust (ADR 0022: comrak and syntect); `http` is C (ADR 0019: llhttp binding);
-- `postgresql` and `mysql` are Rust (ADR 0037: tokio-postgres, sqlx).
--
-- Windows: mlua-sys and the C modules need the Lua 5.5 import library; set LUA_LIB_NAME (for example lua55),
-- LUA_LIB and LUA_INC before running (TLS spike OQ-4). macOS link flags are
-- set by this task (and mirrored in packages/net/native/.cargo/config.toml).
--
-- Profile: the Rust modules are built in release mode (`cargo build --release`) unless HECATE_NATIVE_PROFILE=debug,
-- which builds the debug profile (faster to compile, slower to run, and unoptimised: never for benchmarks, the
-- sanitizers, releases or timing assertions). The installed file is the same either way, so the choice is the
-- caller's and must be part of any cache key of the result.
local util = require("lib.util")
local sanitize = require("lib.sanitize")

-- package -> { crate directory, cargo library name, installed module path (without extension) }
local modules = {
  net = { dir = "native", lib = "hecate_net_tls_native", target = "hecate/net/tls_native" },
  json = { dir = "native", lib = "hecate_json_encoder_native", target = "hecate/json/encoder_native" },
  doc = { dir = "native", lib = "hecate_doc_native", target = "hecate/doc/native" },
  postgresql = { dir = "native", lib = "hecate_postgresql_native", target = "hecate/postgresql/native" },
  mysql = { dir = "native", lib = "hecate_mysql_native", target = "hecate/mysql/native" },
}

-- C modules: package -> { sources (relative to the package), installed module path }
local c_modules = {
  json = { sources = { "csrc/native.c", "csrc/vendor/yyjson.c" }, target = "hecate/json/native" },
  http = {
    sources = { "csrc/native.c", "csrc/vendor/llhttp/api.c", "csrc/vendor/llhttp/http.c", "csrc/vendor/llhttp/llhttp.c" },
    target = "hecate/http/native",
    hidden = true, -- -fvisibility=hidden: only luaopen_* is exported (the llhttp symbols stay private)
  },
  -- sqlite: the amalgamation of SQLite (public domain), compile-time options in `defines` (OQ-182): serialized threading
  -- (https://sqlite.org/threadsafe.html), no extension loading (non-goal of the package), double-quoted string literals
  -- refused (https://sqlite.org/quirks.html, section 8). `libs`: link flags added on Linux (pthread, for the mutexes).
  sqlite = {
    sources = { "csrc/native.c", "csrc/vendor/sqlite3.c" },
    target = "hecate/sqlite/native",
    hidden = true,
    defines = { "SQLITE_THREADSAFE=1", "SQLITE_OMIT_LOAD_EXTENSION", "SQLITE_DQS=0", "SQLITE_DEFAULT_FOREIGN_KEYS=0" },
    libs = "-lpthread",
  },
}

local function lua_include_dir(ctx)
  local candidates = { os.getenv("LUA_INC"), os.getenv("LUA_INCDIR") }
  local exe = util.interpreter():gsub("\\", "/")
  if not exe:find("/", 1, true) and not util.is_windows() then
    exe = util.capture("command -v " .. util.quote(exe)):gsub("%s+$", "")
  end
  local resolved = not util.is_windows() and util.capture("readlink -f " .. util.quote(exe)):gsub("%s+$", "") or ""
  for _, path in ipairs({ exe, resolved }) do
    local bin = path:match("^(.*)/[^/]*$")
    if bin then candidates[#candidates + 1] = bin .. "/../include" end
  end
  local version = _VERSION:match("%d+%.%d+")
  for _, dir in ipairs({ "/usr/local/include", "/usr/include/lua" .. version, "/usr/include" }) do
    candidates[#candidates + 1] = dir
  end
  for _, dir in ipairs(candidates) do
    if dir ~= "" and util.exists(dir .. "/lua.h") then return dir end
  end
  return nil
end

-- Windows: the MSVC compiler (`cl`, `link`) from the environment of the Developer Command Prompt, the Lua headers
-- and the import library of the interpreter's DLL (LUA_INC, LUA_LIB and LUA_LIB_NAME as for Rust, default: the
-- bootstrapped toolchain, `.hecate/toolchain`). /W4 /WX on our own sources, the vendored sources without warnings.
local function build_c_windows(ctx, name, m)
  local toolchain = ctx.root .. "/.hecate/toolchain"
  local include = os.getenv("LUA_INC") or (toolchain .. "/include")
  local libdir = os.getenv("LUA_LIB") or (toolchain .. "/lib")
  local libname = os.getenv("LUA_LIB_NAME") or "lua55"
  local version = _VERSION:match("%d+%.%d+")
  local dest = ("%s/.hecate/rocks/lib/lua/%s/%s.dll"):format(ctx.root, version, m.target)
  util.mkdir(dest:match("^(.*)/[^/]*$"))
  local package_dir = ("%s/packages/%s"):format(ctx.root, name)
  local build_dir = ("%s/.hecate/build/%s"):format(ctx.root, name)
  util.mkdir(build_dir)
  local objects = {}
  for index, source in ipairs(m.sources) do
    local own = not source:find("/vendor/", 1, true)
    local object = ("%s/%d.obj"):format(build_dir, index):gsub("/", "\\")
    local flags = own and "/O2 /std:c11 /W4 /WX" or "/O2 /std:c11 /w"
    for _, define in ipairs(m.defines or {}) do flags = flags .. " /D" .. define end
    local out, ok = util.capture(('cl /nologo /c %s /DLUA_BUILD_AS_DLL /I"%s" /Fo"%s" "%s" 2>&1'):format(
      flags, include:gsub("/", "\\"), object, (package_dir .. "/" .. source):gsub("/", "\\")))
    if not ok then return { ok = false, problems = { "compile failed for " .. source .. ":\n" .. out } } end
    objects[#objects + 1] = '"' .. object .. '"'
  end
  local out, ok = util.capture(('link /nologo /DLL /OUT:"%s" /EXPORT:luaopen_%s /LIBPATH:"%s" %s.lib %s 2>&1'):format(
    dest:gsub("/", "\\"), m.target:gsub("/", "_"), libdir:gsub("/", "\\"), libname, table.concat(objects, " ")))
  if not ok then return { ok = false, problems = { "link failed:\n" .. out } } end
  return { ok = true, problems = {}, output = "installed " .. dest }
end

-- Builds a C module with the system compiler: -Wall -Wextra -Werror on our own sources (coding-standards.md,
-- "C code"), the vendored sources unchanged and without those flags. Windows builds with MSVC (build_c_windows).
local function build_c(ctx, name, m)
  if util.is_windows() then return build_c_windows(ctx, name, m) end
  local include = lua_include_dir(ctx)
  if not include then return { ok = false, problems = { "lua.h not found: set LUA_INC to the Lua include directory" } } end
  local cc = os.getenv("CC") or "cc"
  local sanitized = os.getenv("HECATE_SANITIZE") == "1"
  local macos = util.capture("uname -s") == "Darwin"
  local version = _VERSION:match("%d+%.%d+")
  local dest = ("%s/.hecate/rocks/lib/lua/%s/%s.so"):format(ctx.root, version, m.target)
  util.mkdir(dest:match("^(.*)/[^/]*$"))
  local objects = {}
  local package_dir = ("%s/packages/%s"):format(ctx.root, name)
  local build_dir = ("%s/.hecate/build/%s"):format(ctx.root, name)
  util.mkdir(build_dir)
  for index, source in ipairs(m.sources) do
    local own = not source:find("/vendor/", 1, true)
    local object = ("%s/%d.o"):format(build_dir, index)
    local flags = own and "-std=c11 -O2 -Wall -Wextra -Werror" or "-O2 -w"
    if m.hidden then flags = flags .. " -fvisibility=hidden" end
    for _, define in ipairs(m.defines or {}) do flags = flags .. " -D" .. define end
    if sanitized then flags = flags .. " " .. sanitize.cflags() end
    local out, ok = util.capture(("%s -c -fPIC %s -I%s %s -o %s 2>&1"):format(
      cc, flags, util.quote(include), util.quote(package_dir .. "/" .. source), util.quote(object)))
    if not ok then return { ok = false, problems = { "compile failed for " .. source .. ":\n" .. out } } end
    objects[#objects + 1] = util.quote(object)
  end
  local link = macos and "-bundle -undefined dynamic_lookup" or "-shared"
  if sanitized then link = link .. " -fsanitize=address,undefined" end
  local libs = "-lm" .. ((m.libs and not macos) and (" " .. m.libs) or "")
  local out, ok = util.capture(("%s %s -o %s %s %s 2>&1"):format(cc, link, util.quote(dest), table.concat(objects, " "), libs))
  if not ok then return { ok = false, problems = { "link failed:\n" .. out } } end
  return { ok = true, problems = {}, output = "installed " .. dest }
end

--- Builds the Rust module of a package and installs it. `spec` (flag `--spec`, `doc` only) builds instead the
--- test-only variant with the cargo feature `spec-tests` into `<crate>/target/spec`, installs nothing, and is what
--- the CommonMark specification tests load (the unsafe renderer is not part of the shipped module, ADR 0022).
local function build_rust(ctx, name, m, spec)
  local crate = ("%s/packages/%s/%s"):format(ctx.root, name, m.dir)
  local _, have_cargo = util.capture("cargo --version")
  if not have_cargo then return { ok = false, problems = { "cargo not found: install a Rust toolchain" } } end
  local windows, macos = util.is_windows(), false
  if not windows then macos = util.capture("uname -s") == "Darwin" end
  -- Cargo reads `.cargo/config.toml` from the working directory, not from the manifest's,
  -- so the macOS link flags are passed through the environment as well.
  local env = macos and "RUSTFLAGS='-C link-arg=-undefined -C link-arg=dynamic_lookup' " or ""
  local debug_profile = os.getenv("HECATE_NATIVE_PROFILE") == "debug"
  local profile = debug_profile and "debug" or "release"
  local variant = spec and (" --features spec-tests --target-dir " .. util.quote(crate .. "/target/spec")) or ""
  local out, ok = util.capture(("%scargo build%s --locked%s --manifest-path %s 2>&1"):format(
    env, debug_profile and "" or " --release", variant, util.quote(crate .. "/Cargo.toml")))
  if not ok then return { ok = false, problems = { "cargo build failed:\n" .. out } } end
  if spec then return { ok = true, problems = {}, output = "built the spec-tests variant in " .. crate .. "/target/spec" } end
  local built = ("%s/target/%s/%s%s.%s"):format(crate, profile, windows and "" or "lib", m.lib,
    windows and "dll" or macos and "dylib" or "so")
  local version = _VERSION:match("%d+%.%d+")
  local dest = ("%s/.hecate/rocks/lib/lua/%s/%s.%s"):format(ctx.root, version, m.target, windows and "dll" or "so")
  util.mkdir(dest:match("^(.*)/[^/]*$"))
  local cp = windows and 'copy /Y "%s" "%s" >NUL' or "cp '%s' '%s'"
  if windows then
    built = built:gsub("/", "\\")
    dest = dest:gsub("/", "\\")
  end
  local _, copied = util.capture(cp:format(built, dest))
  if not copied then return { ok = false, problems = { ("cannot copy %s to %s"):format(built, dest) } } end
  return { ok = true, problems = {}, output = "installed " .. dest }
end

--- The installed module paths (`hecate/net/tls_native`, without extension) of the native modules of a package,
--- sorted; empty for a package without any. `pack-rock` ships these files.
---@param name string
---@return string[]
local function targets(name)
  local found = {}
  if modules[name] then found[#found + 1] = modules[name].target end
  if c_modules[name] then found[#found + 1] = c_modules[name].target end
  table.sort(found)
  return found
end

return {
  targets = targets,
  description = "build the native modules of a package (cargo or cc) into .hecate/rocks",
  run = function(ctx)
    local name = ctx.args[1] or "net"
    local c, rust = c_modules[name], modules[name]
    if not c and not rust then return { ok = false, problems = { "no native module for package '" .. name .. "'" } } end
    local result = { ok = true, problems = {} }
    if c then
      result = build_c(ctx, name, c)
      if not result.ok then return result end
    end
    if ctx.args[2] == "--spec" then
      if name ~= "doc" then return { ok = false, problems = { "--spec exists for the package doc only" } } end
      return build_rust(ctx, name, rust, true)
    end
    if rust then
      local built = build_rust(ctx, name, rust)
      if c and built.ok then built.output = result.output .. "\n" .. built.output end
      return built
    end
    return result
  end,
}
