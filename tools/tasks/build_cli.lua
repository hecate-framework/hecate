-- build-cli: builds the `hecate` executable: the C host with the Lua sources of the command-line interface embedded,
-- the native modules it needs linked in statically (luv with libuv, digest, luafilesystem, the JSON codec) and LuaRocks
-- embedded (ADR 0029).
-- Usage: build-cli [--output=<path>] [--strict] [--sanitize] [--static]
--   --strict (implied by CI) fails when a module cannot be linked in; --sanitize (Unix) instruments the host and the C
--   sources of the repository with AddressSanitizer and UndefinedBehaviorSanitizer (the third-party libraries are not).
--   --static (Linux, for the Alpine package: musl) links the executable fully statically (`cc -static`): it then needs no
--   shared library at all. A static executable cannot `dlopen`, so a C rock that `hecate install` builds is not loadable
--   by it (the Lua modules, luv, the JSON codec, luafilesystem and digest are linked in and work). The Rust encoder must be
--   built without its own bundled libc on musl: the release container sets `RUSTFLAGS="-C target-feature=-crt-static"`.
-- Third-party sources (luv with its libuv, lua-digest, luafilesystem, LuaRocks) are cloned into
-- `.hecate/build/cli/deps` at the versions pinned below. A module whose build tool is missing (cmake, cargo) is left
-- out and then found next to the executable or in LUA_CPATH; `hecate doctor` reports what is missing.
-- Unix: `cc` and the static Lua (`lib/liblua.a`). Windows: MSVC (`cl`, from a Developer Command Prompt) and the
-- shared Lua of the bootstrap (`lib/lua55.lib`, `bin/lua55.dll`, copied beside `hecate.exe`).
local util = require("lib.util")
local bundle = require("lib.cli_bundle")
local cmake_diagnostics = require("lib.cmake_diagnostics")
local licences = require("lib.executable_licences")

-- Each dependency is pinned by tag and by the commit that tag must point to: a tag that moved is refused (supply chain).
local LUV = { url = "https://github.com/luvit/luv", tag = "1.53.0-1", commit = "61e08e7b6911b43e4b8d9d16c0fee35f76729354" } -- the version `ci.yml` installs
local LUAROCKS = { url = "https://github.com/luarocks/luarocks", tag = "v3.13.0", commit = "3421bedc2ce2b64e79530bb97497531b014899a8" }
local LFS = { url = "https://github.com/lunarmodules/luafilesystem", tag = "v1_9_0", commit = "a186cca5833691e830ed255e38ace8ff6b870dbf" }
local DIGEST = { url = "https://github.com/osch/lua-digest", tag = "v0.0.1", commit = "9aa12563df9c56a1f5dcf2fd23da46c9c3319884" }

local windows = util.is_windows()

--- The Lua to build against: its directory, and the library to link (static on Unix, the import library on Windows).
---@return string? directory
---@return string? library
local function find_lua(root)
  local candidates = { "/opt/lua-5.5", root .. "/.hecate/toolchain/lua", root .. "/.hecate/toolchain" }
  table.insert(candidates, 1, os.getenv("LUA_DIR") or false)
  local library = windows and "/lib/lua55.lib" or "/lib/liblua.a"
  for _, dir in ipairs(candidates) do
    if dir and util.exists(dir .. "/include/lua.h") and util.exists(dir .. library) then return dir, dir .. library end
  end
  return nil
end

--- Quotes a URL for the shell (`util.quote` turns the slashes of a path into backslashes on Windows).
local function quote_url(url) return windows and ('"' .. url .. '"') or util.quote(url) end

--- Clones `spec` under `deps` once and returns its directory, or nil and the output of git.
local function fetch(deps, name, spec)
  local dir = deps .. "/" .. name
  local function head(path) return (util.capture("git -C " .. util.quote(path) .. " rev-parse HEAD")) end
  if util.exists(dir) then
    if head(dir) == spec.commit then return dir end
    util.remove_tree(dir) -- a checkout of another version (the pin was bumped): fetch it again
  end
  -- Cloned next to its place under a name of its own and moved in only when the place is still free: whatever happens to
  -- the lock of the dependencies, two builds never clone into the same directory, and the one that loses the race uses
  -- the checkout of the other.
  local scratch = ("%s.clone-%d-%d"):format(dir, os.time(), math.random(1, 1 << 30))
  local out, ok = util.capture(("git -c core.autocrlf=false -c core.longpaths=true clone -q --depth 1 --branch %s --recurse-submodules --shallow-submodules %s %s 2>&1")
    :format(spec.tag, quote_url(spec.url), util.quote(scratch)))
  if not ok then
    util.remove_tree(scratch)
    return nil, out
  end
  if head(scratch) ~= spec.commit then
    util.remove_tree(scratch)
    return nil, ("%s: tag %s points to another commit than the pinned %s"):format(spec.url, spec.tag, spec.commit)
  end
  if not util.exists(dir) and os.rename(scratch, dir) then return dir end
  util.remove_tree(scratch) -- another build was first
  if util.exists(dir) and head(dir) == spec.commit then return dir end
  return nil, name .. ": cannot put the checkout in place: " .. dir .. " exists"
end

--- The first file under `dir` (recursively) whose name matches `pattern` (a Lua pattern on the file name).
local function find_file(dir, pattern)
  for _, suffix in ipairs({ ".a", ".lib" }) do
    for _, path in ipairs(util.walk(dir, suffix)) do
      if path:match("([^/\\]+)$"):match(pattern) then return path end
    end
  end
  return nil
end

--- Oldest macOS the executable runs on (also the value of `MACOSX_DEPLOYMENT_TARGET` for C, CMake and cargo).
local MACOS_DEPLOYMENT_TARGET = "11.0"

-- System libraries that libuv and the Rust runtime need on Windows.
local WINDOWS_LIBRARIES = "ws2_32.lib iphlpapi.lib userenv.lib psapi.lib advapi32.lib ntdll.lib dbghelp.lib"
  .. " shell32.lib ole32.lib user32.lib bcrypt.lib kernel32.lib synchronization.lib"

--- The build itself; `release` frees the lock of the dependencies once they are ready.
---@param ctx table
---@param release fun()
---@return table report
local function build(ctx, release)
    local output = ctx.root .. "/.hecate/build/cli/hecate" .. (windows and ".exe" or "")
    local sanitize, static = false, false
    for _, a in ipairs(ctx.args) do
      output = a:match("^%-%-output=(.+)$") or output
      if a == "--sanitize" then sanitize = true end
      if a == "--static" then static = true end
    end
    if sanitize and windows then return { ok = false, problems = { "build-cli: --sanitize runs on Linux and macOS" } } end
    if static and (windows or util.capture("uname -s") ~= "Linux") then return { ok = false, problems = { "build-cli: --static is for Linux (a static executable on macOS and Windows is not supported by the system)" } } end
    if static and sanitize then return { ok = false, problems = { "build-cli: --static and --sanitize cannot be combined" } } end
    -- (_FORTIFY_SOURCE is left out with the sanitizers: they define it themselves, and a redefinition is an error under -Werror.)
    local sanitizer = sanitize and " -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined" or ""
    local lua, lua_library = find_lua(ctx.root)
    if not lua or not lua_library then
      return { ok = false, problems = { "build-cli: no Lua 5.5 with include/lua.h and " .. (windows and "lib/lua55.lib" or "lib/liblua.a") .. " (set LUA_DIR)" } }
    end
    output = output:gsub("\\", "/") -- a Windows path given with backslashes
    local dir = output:match("^(.*)/[^/]*$") or "."
    local deps = ctx.root .. "/.hecate/build/cli/deps"
    util.mkdir(dir)
    util.mkdir(deps)
    local generated = dir .. "/bundle.c"
    local modules = bundle.collect(ctx.root)
    -- The headers of the embedded Lua, as a module: `hecate install` unpacks them for the C rocks (LUA_INCDIR).
    modules[#modules + 1] = bundle.headers_module(lua .. "/include")
    local version_file = io.open(ctx.root .. "/VERSION", "rb")
    local version = version_file and version_file:read("a"):match("%S+") or "0.0.0"
    if version_file then version_file:close() end
    modules[#modules + 1] = { name = "hecate.cli.version", source = ("return %q\n"):format(version) }

    local host = ctx.root .. "/packages/cli/csrc"
    local uname = not windows and util.capture("uname -s") or ""
    local linux = uname == "Linux"
    -- macOS: a binary built on a recent runner must run on older systems. The variable is read by `cc`, CMake and cargo
    -- alike; a value already in the environment wins (a release job may pin another one).
    local macos_env, macos_arch = "", ""
    if uname == "Darwin" then
      -- One architecture, that of the host: never a universal binary by accident (cargo builds for the host too).
      macos_arch = " -arch " .. (util.capture("uname -m"):gsub("%s+$", ""))
      macos_env = "MACOSX_DEPLOYMENT_TARGET=" .. util.quote(os.getenv("MACOSX_DEPLOYMENT_TARGET") or MACOS_DEPLOYMENT_TARGET) .. " "
    end
    local objects, defines, libraries, notes = {}, {}, {}, {}
    local object_suffix = windows and ".obj" or ".o"

    --- Compiles one C file into an object of `dir`; `extra` are include and define options, `strict` adds the
    --- warnings-as-errors of the repository's own sources.
    local function compile(source, extra, strict)
      local object = dir .. "/" .. source:match("([^/]+)%.c$") .. object_suffix
      local cmd
      if windows then
        local defs = {}
        for _, d in ipairs(defines) do defs[#defs + 1] = (d:gsub("^%-D", "/D")) end
        cmd = ("cl /nologo /O2 /MD /TC %s /D_CRT_SECURE_NO_WARNINGS /I%s %s %s /c /Fo%s %s 2>&1"):format(
          strict and "/W4 /WX" or "/W3", util.quote(lua .. "/include"), table.concat(defs, " "),
          (extra or ""):gsub("%f[%S]%-([ID])", "/%1"),
          util.quote(object), util.quote(source))
      else
        cmd = (macos_env .. "cc" .. macos_arch .. " -std=c11 -O2 -fstack-protector-strong" .. (sanitize and "" or " -D_FORTIFY_SOURCE=2") .. sanitizer .. " %s -I%s %s %s -c -o %s %s 2>&1"):format(strict and "-Wall -Wextra -Werror" or "",
          util.quote(lua .. "/include"), table.concat(defines, " "), extra or "", util.quote(object), util.quote(source))
      end
      local out, ok = util.capture(cmd)
      if not ok then return nil, out end
      objects[#objects + 1] = util.quote(object)
      return true
    end
    local strict_build = os.getenv("CI") ~= nil -- a missing module is a failure in CI (a build without luv cannot start the reactor)
    for _, a in ipairs(ctx.args) do if a == "--strict" then strict_build = true end end
    local function skip(what, why) notes[#notes + 1] = what .. " is not linked in: " .. why end
    local function fail(what, why) return { ok = false, problems = { "build-cli: " .. what .. ": " .. tostring(why) } } end

    -- luv and libuv (CMake builds libuv from the submodule).
    local luv_dir, why = fetch(deps, "luv", LUV)
    if not luv_dir then skip("luv", "cannot clone: " .. tostring(why))
    else
      local build = deps .. "/luv-build-" .. LUV.commit:sub(1, 8)
      local function built() return find_file(build, "^libluv[_a]*%.%a+$") or find_file(build, "^luv%.lib$") or find_file(build, "^luv_a%.lib$") end
      if not built() then
        local _, have_cmake = util.capture("cmake --version")
        local out, ok
        -- The lock is held: nobody else is using this directory. One that exists without a finished build is what a failed
        -- or interrupted configure left behind, and CMake would configure on top of it; start from an empty one.
        if util.exists(build) then util.remove_tree(build) end
        if have_cmake then
          out, ok = util.capture((macos_env .. "cmake -S %s -B %s -DBUILD_MODULE=OFF -DBUILD_STATIC_LIBS=ON -DWITH_LUA_ENGINE=Lua -DLUA_BUILD_TYPE=System -DLUA_INCLUDE_DIR=%s -DLUA_LIBRARIES=%s -DWITH_SHARED_LIBUV=OFF -DCMAKE_BUILD_TYPE=Release" .. (macos_arch ~= "" and " -DCMAKE_OSX_ARCHITECTURES=" .. macos_arch:match("%S+$") or "") .. " 2>&1 && " .. macos_env .. "cmake --build %s --config Release -j4 2>&1")
            :format(util.quote(luv_dir), util.quote(build), util.quote(lua .. "/include"), util.quote(lua_library), util.quote(build)))
        end
        if have_cmake and not ok then
          -- The reason of a failure that is seen once on a runner is in the logs of CMake, which the next run does not have:
          -- put them in the report, then leave no half-configured directory for the next build.
          out = out .. "\n" .. cmake_diagnostics.collect(build)
          util.remove_tree(build)
        end
        if not have_cmake or not ok then skip("luv", have_cmake and ("cmake failed:\n" .. out) or "cmake not found") end
      end
      local luv_library = built()
      local uv_library = find_file(build .. "/deps/libuv", "^libuv%.%a+$") or find_file(build .. "/deps/libuv", "^uv_a%.lib$")
        or find_file(build .. "/deps/libuv", "^libuv_a%.%a+$")
      if luv_library and uv_library then
        libraries[#libraries + 1] = util.quote(luv_library)
        libraries[#libraries + 1] = util.quote(uv_library)
        defines[#defines + 1] = "-DHECATE_STATIC_LUV"
      elseif not notes[#notes] then
        skip("luv", "the static libraries were not found in " .. build)
      end
    end

    -- LuaRocks (Lua sources embedded, run by `hecate --luarocks`) and luafilesystem, which it requires.
    local luarocks_dir, luarocks_why = fetch(deps, "luarocks", LUAROCKS)
    if not luarocks_dir then skip("LuaRocks", "cannot clone: " .. tostring(luarocks_why))
    else
      for _, m in ipairs(bundle.collect_luarocks(luarocks_dir)) do modules[#modules + 1] = m end
      defines[#defines + 1] = "-DHECATE_EMBEDDED_LUAROCKS"
    end
    local lfs_dir, lfs_why = fetch(deps, "luafilesystem", LFS)
    if not lfs_dir then skip("luafilesystem", "cannot clone: " .. tostring(lfs_why))
    else
      local ok, err = compile(lfs_dir .. "/src/lfs.c", "-D_GNU_SOURCE -I" .. util.quote(lfs_dir .. "/src"))
      if not ok then return fail("luafilesystem", err) end
      defines[#defines + 1] = "-DHECATE_STATIC_LFS"
    end

    local f = assert(io.open(generated, "wb"))
    f:write(bundle.render(modules))
    f:close()

    -- digest (SHA-256 of `hecate.cli.digest`); digestlib.c includes md5.c and sha2.c, the version comes from the rockspec
    -- in a normal build.
    local digest_dir, digest_why = fetch(deps, "lua-digest", DIGEST)
    if not digest_dir then skip("digest", "cannot clone: " .. tostring(digest_why))
    else
      local ok, err = compile(digest_dir .. "/digestlib.c", "-I" .. util.quote(digest_dir) .. " -DLUA_DIGEST_VERSION=" .. DIGEST.tag:sub(2))
      if not ok then return fail("digest", err) end
      defines[#defines + 1] = "-DHECATE_STATIC_DIGEST"
    end

    -- hecate.json: the decoder (C over yyjson) and the encoder (Rust, linked as a static library).
    local json = ctx.root .. "/packages/json/csrc"
    local ok_native, e_native = compile(json .. "/native.c", "-I" .. util.quote(json), true)
    local ok_yyjson, e_yyjson = compile(json .. "/vendor/yyjson.c", "-I" .. util.quote(json))
    if not (ok_native and ok_yyjson) then return fail("json decoder", e_native or e_yyjson) end
    defines[#defines + 1] = "-DHECATE_STATIC_JSON_DECODER"
    local _, have_cargo = util.capture("cargo --version")
    if not have_cargo then skip("the JSON encoder", "cargo not found")
    else
      local rust = deps .. "/rust"
      -- On Windows, Git for Windows can put its coreutils `link.exe` before the MSVC one on the path, and rustc would
      -- take it as the linker: name the MSVC linker explicitly.
      local env = ""
      if windows then
        -- Prefer a linker under a Visual Studio tree (`\VC\Tools\MSVC\`); any other `link.exe` that is not Git's
        -- coreutils (`usr\bin`, `mingw64\bin`, `msys`) comes second. `2>nul`: `where` writes its error to the console.
        local msvc, other
        for line in util.capture("where link.exe 2>nul"):gmatch("[^\r\n]+") do
          local lower = line:lower()
          if lower:find("[/\\]vc[/\\]tools[/\\]msvc[/\\]") then msvc = msvc or line
          elseif not (lower:find("[/\\]usr[/\\]bin[/\\]") or lower:find("[/\\]mingw%d*[/\\]") or lower:find("[/\\]msys")) then other = other or line end
        end
        local linker = msvc or other
        if linker then
          env = ('set "CARGO_TARGET_X86_64_PC_WINDOWS_MSVC_LINKER=%s" && set "CARGO_TARGET_AARCH64_PC_WINDOWS_MSVC_LINKER=%s" && '):format(linker, linker)
        else
          skip("the JSON encoder", "no MSVC link.exe on the path (only Git's coreutils one, or none): run from a Visual Studio developer prompt")
        end
      end
      local out, ok = util.capture((env .. macos_env .. "cargo rustc --release --locked --lib --crate-type staticlib --manifest-path %s --target-dir %s 2>&1")
        :format(util.quote(ctx.root .. "/packages/json/native/Cargo.toml"), util.quote(rust)))
      local library = rust .. "/release/" .. (windows and "hecate_json_encoder_native.lib" or "libhecate_json_encoder_native.a")
      if not ok or not util.exists(library) then skip("the JSON encoder", "cargo failed:\n" .. out)
      else
        libraries[#libraries + 1] = util.quote(library)
        defines[#defines + 1] = "-DHECATE_STATIC_JSON_ENCODER"
      end
    end

    release() -- the dependencies are ready: the lock is for them only
    -- The host and the link.
    local ok_host, e_host = compile(host .. "/hecate.c", "-I" .. util.quote(host), true)
    if not ok_host then return fail("host", e_host) end
    local ok_bundle, e_bundle = compile(generated, "-I" .. util.quote(host))
    if not ok_bundle then return fail("bundle", e_bundle) end
    local cmd
    if windows then
      -- Through `cl`, which drives the linker: a bare `link` may be the coreutils one that Git for Windows puts first.
      cmd = ("cl /nologo /Fe%s %s %s %s /link /MANIFEST:EMBED /MANIFESTINPUT:%s %s 2>&1"):format(util.quote(output), table.concat(objects, " "),
        table.concat(libraries, " "), util.quote(lua_library), util.quote(host .. "/hecate.manifest"), WINDOWS_LIBRARIES)
    else
      cmd = table.concat({
        macos_env .. "cc" .. macos_arch .. sanitizer, "-o", util.quote(output), table.concat(objects, " "), table.concat(libraries, " "), util.quote(lua_library),
        static and "-static" or "", linux and "-Wl,-E -Wl,-z,relro,-z,now" or "-Wl,-export_dynamic", "-lm", "-lpthread", linux and "-ldl -lrt" or "", "2>&1",
      }, " ")
    end
    local out, ok = util.capture(cmd)
    if not ok then return fail("link", out) end
    if windows then -- the shared Lua sits beside the executable
      local _, copied = util.capture(('copy /Y "%s" "%s" >NUL'):format((lua .. "/bin/lua55.dll"):gsub("/", "\\"), (dir .. "/lua55.dll"):gsub("/", "\\")))
      if not copied then return fail("lua55.dll", "cannot copy " .. lua .. "/bin/lua55.dll") end
      -- The import library too, beside the DLL: LuaRocks links the rocks it builds (`luv`) against the embedded Lua.
      local _, lib_copied = util.capture(('copy /Y "%s" "%s" >NUL'):format((lua .. "/lib/lua55.lib"):gsub("/", "\\"), (dir .. "/lua55.lib"):gsub("/", "\\")))
      if not lib_copied then return fail("lua55.lib", "cannot copy " .. lua .. "/lib/lua55.lib") end
    end
    -- The licences of what the executable links: they travel with it (OQ-171), so a missing licence file fails the build.
    local notices, notice_problems = licences.compose({
      root = ctx.root, deps = deps, lua_include = lua .. "/include",
      read = function(path) local f = io.open(path, "rb") if not f then return nil end local text = f:read("a") f:close() return text end,
    })
    if #notice_problems > 0 then return { ok = false, problems = notice_problems } end
    local notice_file = assert(io.open(dir .. "/" .. licences.FILE_NAME, "wb"))
    notice_file:write(notices)
    notice_file:close()
    for _, n in ipairs(notes) do io.stderr:write("build-cli: ", n, "\n") end
    if strict_build and #notes > 0 then return { ok = false, problems = notes } end
    return { ok = true, problems = {}, output = output, notes = notes }
end

return {
  description = "build the hecate executable: C host, CLI and LuaRocks embedded, native modules linked (Linux, macOS, Windows)",
  run = function(ctx)
    -- Several builds can run at once (the tests of `tools` run in a pool of workers) and share the directory where the
    -- dependencies are cloned and built: the part that touches it holds a lock directory (`mkdir` is atomic).
    local lock = ctx.root .. "/.hecate/build/cli/deps.lock"
    util.mkdir(ctx.root .. "/.hecate/build/cli")
    local nul = windows and ">nul 2>&1" or ">/dev/null 2>&1"
    -- The owner writes the time it took the lock in a file inside it: a lock is stale only when that time is old (a cold
    -- build on Windows takes longer than a quarter of an hour, so waiting a fixed time would take a live lock), or when
    -- the file never appeared (the owner died between `mkdir` and the write).
    local stamp_path = lock .. "/taken"
    local STALE_AFTER = 3 * 3600
    local UNSTAMPED_AFTER = 30 -- consecutive seconds without a stamp, not the time spent waiting: another owner may have taken the lock meanwhile
    local unstamped = 0
    while os.execute("mkdir " .. util.quote(lock) .. " " .. nul) ~= true do
      local handle = io.open(stamp_path, "r")
      local taken = handle and tonumber(handle:read("l")) or nil
      if handle then handle:close() end
      if taken then unstamped = 0 else unstamped = unstamped + 1 end
      if (taken and os.time() - taken > STALE_AFTER) or unstamped >= UNSTAMPED_AFTER then
        util.remove_tree(lock) -- a lock left by a build that died
        unstamped = 0
      end
      os.execute(windows and "ping -n 2 127.0.0.1 >nul" or "sleep 1")
    end
    local stamp = io.open(stamp_path, "w")
    if stamp then stamp:write(tostring(os.time()), "\n"); stamp:close() end
    local released = false
    local function release()
      if not released then
        released = true
        util.remove_tree(lock)
      end
    end
    local ok, result = pcall(build, ctx, release)
    release()
    if not ok then error(result, 0) end
    return result
  end,
}
