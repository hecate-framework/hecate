local test = require("hecate.test")
local reactor = require("hecate.reactor")
local app = require("hecate.cli.app")
local package_command = require("hecate.cli.commands.package")
local T = test.Case("CliPackageCommandTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test
local here = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$") or "."
local nested = dofile(here .. "/../support/nested_guard.lua")

local MANIFEST = 'return { name = "shop", version = "0.2.0" }'

local function run(args, opts)
  opts = opts or {}
  local written, removed, spawned = {}, {}, {}
  local present = opts.present or { ["/work/shop/hecate.project.lua"] = MANIFEST, ["/work/shop/hecate.lock"] = true,
    ["/work/shop/main.lua"] = true, ["/work/shop/src"] = true, ["/work/shop/lua_modules"] = true, ["/work/shop/config"] = true }
  local dependencies = {
    fs = {
      read = function(path) local value = present[path]; return type(value) == "string" and value or nil end,
      exists = function(path) return present[path] ~= nil end,
      write = function(path, text) written[path] = text end,
      remove = function(path) removed[#removed + 1] = path end,
      list = function(path)
        local tree = opts.config_tree or { ["/work/shop/config"] = { { name = "default.lua", type = "file" } } }
        if tree["/work/shop/src"] == nil then tree["/work/shop/src"] = { { name = "app.lua", type = "file" } } end
        return tree[path] or {}
      end,
    },
    run = nested.run,
    run_process = function(program, process_args, options)
      spawned[#spawned + 1] = { program = program, args = process_args, options = options }
      return { code = opts.code or 0, stdout = "", stderr = opts.stderr or "" }
    end,
    sha256_file = function() return string.rep("ab", 32) end,
    tar = "tar",
    windows = opts.windows == true,
  }
  local out, err = {}, {}
  local command = setmetatable({ run = function(context) return package_command.execute(context, dependencies) end }, { __index = package_command })
  local code = app.run(args, {
    commands = { command },
    runtime = { hecate_version = "0.1.0", lua_version = "5.5.1", platform = "linux-x86_64", project_dir = "/work/shop" },
    write = function(text) out[#out + 1] = text end,
    write_error = function(text) err[#err + 1] = text end,
  })
  return code, table.concat(out, "\n"), table.concat(err, "\n"), written, removed, spawned
end

function T:test_the_archive_holds_the_content_and_a_release_file_and_a_checksum_goes_next_to_it()
  local code, out, _, written, removed, spawned = run({ "package" })
  self:assert_equal(0, code)
  self:assert_true(out:find("shop-0.2.0-linux-x86_64.tar.gz", 1, true) ~= nil, out)
  self:assert_equal("tar", spawned[1].program)
  self:assert_equal("-z -c -f /work/shop/shop-0.2.0-linux-x86_64.tar.gz -C /work/shop RELEASE hecate.project.lua hecate.lock main.lua src/app.lua config/default.lua lua_modules",
    table.concat(spawned[1].args, " "))
  self:assert_true(written["/work/shop/RELEASE"]:find("version = 0.2.0", 1, true) ~= nil)
  self:assert_true(written["/work/shop/RELEASE"]:find("platform = linux-x86_64", 1, true) ~= nil)
  self:assert_equal("/work/shop/RELEASE", removed[1])
  self:assert_equal(string.rep("ab", 32) .. "  shop-0.2.0-linux-x86_64.tar.gz\n", written["/work/shop/shop-0.2.0-linux-x86_64.tar.gz.sha256"])
end

function T:test_config_is_optional_and_a_zip_is_written_on_windows()
  local present = { ["/work/shop/hecate.project.lua"] = MANIFEST, ["/work/shop/hecate.lock"] = true, ["/work/shop/main.lua"] = true,
    ["/work/shop/src"] = true, ["/work/shop/lua_modules"] = true, tar = true }
  local code, _, _, _, _, spawned = run({ "package", "--output=/out/r.zip" }, { present = present, windows = true })
  self:assert_equal(0, code)
  self:assert_equal("-a -c -f /out/r.zip -C /work/shop RELEASE hecate.project.lua hecate.lock main.lua src/app.lua lua_modules", table.concat(spawned[1].args, " "))
end

function T:test_an_output_with_a_colon_cannot_be_read_as_a_remote_file_by_tar()
  local code, _, _, _, _, spawned = run({ "package", "--output=host:evil.tar.gz" })
  self:assert_equal(0, code)
  self:assert_equal("./host:evil.tar.gz", spawned[1].args[4])
  local _, _, _, _, _, absolute = run({ "package", "--output=/tmp/a:b.tar.gz" })
  self:assert_equal("/tmp/a:b.tar.gz", absolute[1].args[4])
end

function T:test_the_suffix_of_the_output_names_the_format()
  local code, _, err, _, _, spawned = run({ "package", "--output=/out/r.zip" })
  self:assert_equal(2, code)
  self:assert_true(err:find(".tar.gz", 1, true) ~= nil, err)
  self:assert_equal(0, #spawned)
  self:assert_equal(2, (run({ "package", "--output=/out/release" })))
  self:assert_equal(0, (run({ "package", "--output=/out/r.tgz" })))
end

function T:test_a_missing_tar_on_windows_is_explained_and_macos_metadata_is_not_archived()
  local present = { ["/work/shop/hecate.project.lua"] = MANIFEST, ["/work/shop/hecate.lock"] = true, ["/work/shop/main.lua"] = true,
    ["/work/shop/src"] = true, ["/work/shop/lua_modules"] = true }
  local code, _, err, _, _, spawned = run({ "package", "--output=/out/r.zip" }, { present = present, windows = true })
  self:assert_equal(1, code)
  self:assert_true(err:find("tar was not found", 1, true) ~= nil, err)
  self:assert_equal(0, #spawned)
  local _, _, _, _, _, ok = run({ "package" })
  self:assert_equal("1", ok[1].options.env.COPYFILE_DISABLE)
end

function T:test_a_missing_lock_or_tree_is_refused_with_the_command_that_fixes_it()
  local present = { ["/work/shop/hecate.project.lua"] = MANIFEST, ["/work/shop/main.lua"] = true, ["/work/shop/src"] = true }
  local code, _, err = run({ "package" }, { present = present })
  self:assert_equal(1, code)
  self:assert_true(err:find("hecate install", 1, true) ~= nil, err)
  present["/work/shop/hecate.lock"] = true
  local code2, _, err2 = run({ "package" }, { present = present })
  self:assert_equal(1, code2)
  self:assert_true(err2:find("install --frozen", 1, true) ~= nil, err2)
end

function T:test_a_failing_tar_is_reported_and_release_is_removed_anyway()
  local code, _, err, _, removed = run({ "package" }, { code = 2, stderr = "tar: boom" })
  self:assert_equal(1, code)
  self:assert_true(err:find("tar: boom", 1, true) ~= nil, err)
  self:assert_equal("/work/shop/RELEASE", removed[1])
end

function T:test_secret_looking_files_of_config_stay_out_of_the_archive()
  local tree = {
    ["/work/shop/config"] = {
      { name = "default.lua", type = "file" }, { name = "production.lua", type = "file" },
      { name = ".env", type = "file" }, { name = ".env.local", type = "file" }, { name = "prod.env", type = "file" },
      { name = "Secrets.toml", type = "file" }, { name = "db_secret.lua", type = "file" }, { name = "a.PEM", type = "file" },
      { name = "tls.key", type = "file" }, { name = "store.p12", type = "file" }, { name = "id_rsa", type = "file" },
      { name = ".netrc", type = "file" }, { name = "credentials.json", type = "file" }, { name = "password.txt", type = "file" },
      { name = "prod", type = "directory" }, { name = "link", type = "link" },
    },
    ["/work/shop/config/prod"] = { { name = ".env.production", type = "file" }, { name = "app.lua", type = "file" } },
  }
  local _, _, _, _, _, spawned = run({ "package" }, { config_tree = tree })
  local args = " " .. table.concat(spawned[1].args, " ") .. " "
  for _, kept in ipairs({ "config/default.lua", "config/production.lua", "config/prod/app.lua" }) do
    self:assert_true(args:find(" " .. kept .. " ", 1, true) ~= nil, kept .. " in" .. args)
  end
  for _, left_out in ipairs({ ".env", "prod.env", "Secrets.toml", "db_secret", "a.PEM", "tls.key", "store.p12", "id_rsa", ".netrc",
    "credentials.json", "password.txt", ".env.production", "link" }) do
    self:assert_true(args:find(left_out, 1, true) == nil, left_out .. " in" .. args)
  end
  self:assert_true(not args:find("%-%-exclude"), "no tar pattern is used: " .. args)
end

function T:test_an_entry_of_config_whose_type_the_file_system_does_not_say_stops_the_archive()
  local tree = { ["/work/shop/config"] = { { name = "default.lua", type = "file" }, { name = "odd.lua", type = "unknown" } } }
  local code, _, err, _, _, spawned = run({ "package" }, { config_tree = tree })
  self:assert_equal(1, code)
  self:assert_true(err:find("config/odd.lua", 1, true) ~= nil, err)
  self:assert_equal(0, #spawned)
end

function T:test_src_gets_the_same_denylist_and_links_are_left_out_but_lua_modules_goes_whole()
  -- S9: every directory of the project's own files, not `config/` only; `lua_modules/` is what the lock verified.
  local tree = { ["/work/shop/src"] = { { name = "app.lua", type = "file" }, { name = "credentials.lua", type = "file" }, { name = "shortcut", type = "link" } } }
  local _, _, _, _, _, spawned = run({ "package" }, { config_tree = tree })
  local args = " " .. table.concat(spawned[1].args, " ") .. " "
  self:assert_true(args:find(" src/app.lua ", 1, true) ~= nil, args)
  self:assert_true(args:find("credentials", 1, true) == nil and args:find("shortcut", 1, true) == nil, args)
  self:assert_true(args:find(" lua_modules", 1, true) ~= nil, args)
end

function T:test_release_is_removed_before_it_is_written_so_a_link_is_not_followed_and_after_a_crashing_tar()
  local code, _, _, _, removed = run({ "package" })
  self:assert_equal(0, code)
  self:assert_equal("/work/shop/RELEASE", removed[1])
  self:assert_equal("/work/shop/RELEASE", removed[2])
end

--- End to end with the real file system and the real `tar` (the digest is the only stub: its native rock is tested apart),
--- in a directory whose name holds a space and, where the test's own Lua can create it, non-ASCII characters.
function T:test_a_real_archive_from_a_directory_with_a_space_and_non_ascii_characters()
  local windows = package.config:sub(1, 1) == "\\"
  local base = os.tmpname()
  os.remove(base)
  -- Some Lua builds on Windows name a file at the root of the drive, where an unprivileged user cannot write; others already name one under TEMP.
  if windows and not base:match("^%a:") then base = (os.getenv("TEMP") or ".") .. base end
  local project = base .. (windows and " shop dir" or " shop dir caf\xC3\xA9-\xE6\x9D\x8E")
  -- `cmd.exe` builtins refuse `/` in paths; the same builtin on Unix takes the path as it is.
  local function native(path) return windows and (path:gsub("/", "\\")) or path end
  local function mkdir(path) os.execute((windows and "mkdir " or "mkdir -p ") .. '"' .. native(path) .. '"' .. (windows and " >NUL 2>&1" or "")) end
  local function put(path, text)
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
  end
  local ok, failure = pcall(function()
    mkdir(project .. "/src")
    mkdir(project .. "/config")
    mkdir(project .. "/lua_modules")
    put(project .. "/hecate.project.lua", MANIFEST)
    put(project .. "/hecate.lock", "return {}\n")
    put(project .. "/main.lua", "return 1\n")
    put(project .. "/src/app.lua", "return 2\n")
    put(project .. "/config/default.lua", "return {}\n")
    put(project .. "/config/production.env", "TOKEN=secret\n")
    put(project .. "/config/db_secret.lua", "return 'x'\n")
    put(project .. "/lua_modules/m.lua", "return 3\n")
    mkdir(project .. "/lua_modules/p/config")
    put(project .. "/lua_modules/p/config/vendored.key", "kept: vendored data\n")
    mkdir(project .. "/src/config")
    put(project .. "/src/config/y.pem", "left out: the denylist covers src/ too\n")
    put(project .. "/config/Secrets.toml", "token = 1\n")
    local root = os.getenv("SystemRoot") or "C:\\Windows"
    local tar = windows and (root .. "\\System32\\tar.exe") or "tar"
    local archive = project .. (windows and "/out.zip" or "/out.tar.gz")
    local out, err = {}, {}
    local command = setmetatable({ run = function(context)
      return package_command.execute(context, {
        fs = {
          read = function(path) if not reactor.fs.stat(path) then return nil end return (reactor.fs.read_file(path)) end,
          exists = function(path) return reactor.fs.stat(path) ~= nil end,
          write = function(path, text) reactor.fs.write_file(path, text) end,
          remove = function(path) pcall(reactor.fs.remove, path) end,
          list = function(path) return reactor.fs.list(path) end,
        },
        run = function(task) return reactor.run(task) end,
        run_process = function(program, args, options) return reactor.run_process(program, args, options) end,
        sha256_file = function() return string.rep("cd", 32) end,
        tar = tar,
        windows = windows,
      })
    end }, { __index = package_command })
    local code = app.run({ "package", "--output=" .. archive }, {
      commands = { command },
      runtime = { hecate_version = "0.1.0", lua_version = "5.5.1", platform = windows and "windows-x86_64" or "linux-x86_64", project_dir = project },
      write = function(text) out[#out + 1] = text end,
      write_error = function(text) err[#err + 1] = text end,
    })
    self:assert_equal(0, code, table.concat(err, "\n"))
    -- `cmd.exe /c` strips the first and the last quote of a line that starts with one: the whole command gets a pair of its own.
    local listing_command = '"' .. tar .. '" -tf "' .. archive .. '" 2>&1'
    local handle = assert(io.popen(windows and ('"' .. listing_command .. '"') or listing_command))
    local listing = handle:read("a")
    handle:close()
    for _, member in ipairs({ "RELEASE", "src/app.lua", "config/default.lua", "lua_modules/m.lua", "hecate.lock" }) do
      self:assert_true(listing:find(member, 1, true) ~= nil, member .. " in\n" .. listing)
    end
    self:assert_true(listing:find("vendored.key", 1, true) ~= nil, listing) -- outside config/: never filtered
    self:assert_true(listing:find("y.pem", 1, true) == nil, listing) -- src/ has the denylist too (S9)
    self:assert_true(listing:find("Secrets.toml", 1, true) == nil, listing)
    self:assert_true(listing:find("production.env", 1, true) == nil, listing)
    self:assert_true(listing:find("db_secret", 1, true) == nil, listing)
    self:assert_true(reactor.run(function() return reactor.fs.stat(project .. "/RELEASE") end) == nil, "RELEASE must be removed")
  end)
  os.execute((windows and 'rmdir /s /q "' or 'rm -rf "') .. native(project) .. '"')
  if not ok then error(failure, 0) end
end

return require("hecate.core").finalise(T)
