-- `hecate package [--output <file>]`: the release archive of the project, for a server without Docker (cli-and-packaging.md,
-- "Delivery to a server"): `hecate.project.lua`, `hecate.lock`, `main.lua`, `src/`, `config/` and `lua_modules/` (what
-- `hecate install --frozen` gave), a `RELEASE` file (project version, Hecate version, Lua release, platform) and a `.sha256` next to
-- the archive. Tests, `.git`, `.hecate/` and the documentation site stay out. The archive is `<name>-<version>-<platform>.tar.gz`
-- (a `.zip` on Windows), written in the directory of the project unless `--output` says otherwise.
global <const> require, error, ipairs, string, table, os, type, tostring, package, pcall

local core = require("hecate.core")
local manifest_module = require("hecate.cli.manifest")

local MANIFEST = "hecate.project.lua"
local LOCK = "hecate.lock"
--- What goes into the archive when it exists, in this order; the first three are required.
local CONTENT = { MANIFEST, LOCK, "main.lua", "src", "config", "lua_modules" }
local REQUIRED = { [MANIFEST] = true, [LOCK] = true, ["main.lua"] = true, src = true }

--- `config/` holds the layers, never secrets (cli-and-packaging.md): the files of `config/` that look like secrets stay
--- out of the archive. The command lists the directory and gives `tar` the files it keeps, one by one, so no tar
--- pattern is involved (GNU tar and bsdtar match patterns differently, and a pattern also hits files elsewhere in the
--- tree). A denylist of names, compared without case: it narrows the mistake, it does not replace not committing secrets.
local SECRET_SUFFIXES = { ".env", ".pem", ".key", ".p12", ".pfx", ".jks" }
local SECRET_PARTS = { "secret", "password", "credential" }
local SECRET_NAMES = { id_rsa = true, id_dsa = true, id_ecdsa = true, id_ed25519 = true, [".netrc"] = true }

---@param name string  a file name
---@return boolean
local function looks_secret(name)
  local lowered = name:lower()
  if lowered:sub(1, 4) == ".env" or SECRET_NAMES[lowered] then return true end
  for _, suffix in ipairs(SECRET_SUFFIXES) do
    if lowered:sub(-#suffix) == suffix then return true end
  end
  for _, part in ipairs(SECRET_PARTS) do
    if lowered:find(part, 1, true) then return true end
  end
  return false
end

---@class hecate.cli.PackageFileSystem  what the command does inside `run` (the reactor): the file system calls suspend
---@field read async fun(path: string): string?
---@field exists async fun(path: string): boolean
---@field write async fun(path: string, text: string)
---@field remove async fun(path: string)
---@field list async fun(path: string): { name: string, type: string }[]  the entries of a directory

---@class hecate.cli.PackageDependencies
---@field fs hecate.cli.PackageFileSystem
---@field run fun(main: async fun(): any): any
---@field run_process async fun(program: string, args: string[], options: table): { code: integer, stdout: string, stderr: string }
---@field sha256_file fun(path: string): string  raises when the file cannot be read
---@field tar string  the program that writes archives (`tar`; on Windows the one of System32)
---@field windows boolean

--- The text of the `RELEASE` file.
---@param manifest hecate.cli.Manifest
---@param runtime hecate.cli.Runtime
---@return string text
local function release_text(manifest, runtime)
  return table.concat({
    "name = " .. manifest.name,
    "version = " .. tostring(manifest.version),
    "hecate = " .. runtime.hecate_version,
    "lua = " .. runtime.lua_version,
    "platform = " .. runtime.platform,
    "",
  }, "\n")
end

--- The files of `directory` (a path in the project, relative to it) that go into the archive: regular files whose name
--- does not look like a secret, found recursively; symbolic links and special files are left out. Sorted.
---@param fs hecate.cli.PackageFileSystem
---@param project string
---@param directory string  relative, for example `config`
---@param out string[]
local function collect(fs, project, directory, out)
  local entries = fs.list(project .. "/" .. directory)
  table.sort(entries, function(a, b) return a.name < b.name end)
  for _, entry in ipairs(entries) do
    local relative = directory .. "/" .. entry.name
    if entry.type == "directory" then collect(fs, project, relative, out)
    elseif entry.type == "file" then
      if not looks_secret(entry.name) then out[#out + 1] = relative end
    elseif entry.type ~= "link" and entry.type ~= "socket" and entry.type ~= "fifo" and entry.type ~= "char" and entry.type ~= "block" then
      -- Some file systems report no type: leaving the entry out silently could drop a layer of the configuration.
      error(core.ConfigurationError({ message = "hecate package: the file system does not say what " .. relative .. " is (type '"
        .. tostring(entry.type) .. "'): move it out of config/ or pass the archive to another tool", context = { path = relative } }), 0)
    end
  end
end

--- The `package` command.
---@class hecate.cli.commands.package: hecate.cli.Command
---@field execute fun(context: hecate.cli.Context, dependencies: hecate.cli.PackageDependencies): integer
local command = {
  name = "package",
  summary = "Write the release archive of the project (for a server without Docker)",
  options = {
    { name = "output", takes_value = true, value = "file", summary = "Write the archive here (default: <name>-<version>-<platform>.tar.gz in the project)" },
  },
}

--- Runs the command.
---@param context hecate.cli.Context
---@param dependencies hecate.cli.PackageDependencies
---@return integer exit_code
function command.execute(context, dependencies)
  local project = (context.runtime.project_dir or "."):gsub("/+$", "")
  local text = dependencies.run(function() return (dependencies.fs.read(project .. "/" .. MANIFEST)) end)
  if text == nil then
    error(core.ConfigurationError({ message = MANIFEST .. " not found in the current directory: run `hecate new <name>` to create a project" }), 0)
  end
  local manifest = manifest_module.parse(text)
  local version = manifest.version or "0.0.0"
  local default_name = ("%s-%s-%s.%s"):format(manifest.name, version, context.runtime.platform, dependencies.windows and "zip" or "tar.gz")
  local output = context.arguments.options.output --[[@as string?]] or (project .. "/" .. default_name)
  -- The format comes from the name: bsdtar (`-a`, Windows) reads it from the suffix, and a name that says otherwise
  -- than what is written would mislead whoever unpacks it.
  local lowered = output:lower()
  local suffix_ok = lowered:match("%.tar%.gz$") or lowered:match("%.tgz$") or (dependencies.windows and lowered:match("%.zip$"))
  if not suffix_ok then
    context.print_error("hecate package: --output must end in " .. (dependencies.windows and ".zip, .tar.gz or .tgz" or ".tar.gz or .tgz") .. " (got '" .. output .. "')")
    return 2
  end
  -- GNU tar reads `host:path` as a file on another machine (and may start `rsh`): a relative name is anchored with `./`.
  if not dependencies.windows and not output:match("^/") then output = "./" .. output end
  return dependencies.run(function()
    if dependencies.windows and not dependencies.fs.exists(dependencies.tar) then
      context.print_error("hecate package: " .. dependencies.tar .. " was not found: Windows 10 (1803) and later ship it; install it, or write the archive with another tool")
      return 1
    end
    local content = {}
    for _, name in ipairs(CONTENT) do
      if (name == "config" or name == "src") and dependencies.fs.exists(project .. "/" .. name) then
        -- The denylist and the exclusion of links apply to every directory of the project's own files (S9);
        -- `lua_modules/` is what the lock verified, and a rock may own a file named like a secret.
        collect(dependencies.fs, project, name, content)
      elseif dependencies.fs.exists(project .. "/" .. name) then content[#content + 1] = name
      elseif REQUIRED[name] then
        local advice = name == LOCK and "run `hecate install` and commit hecate.lock" or "the project must have it"
        context.print_error("hecate package: " .. name .. " not found in the project: " .. advice)
        return 1
      end
    end
    if not dependencies.fs.exists(project .. "/lua_modules") then
      context.print_error("hecate package: lua_modules/ not found: run `hecate install --frozen` first, on the platform of the server")
      return 1
    end
    -- RELEASE is written next to the content for the archive, and removed after it.
    -- A `RELEASE` that is a symbolic link would be written through: remove it first (S9).
    dependencies.fs.remove(project .. "/RELEASE")
    dependencies.fs.write(project .. "/RELEASE", release_text(manifest, context.runtime))
    local arguments = { dependencies.windows and "-a" or "-z", "-c", "-f", output }
    for _, word in ipairs({ "-C", project, "RELEASE" }) do arguments[#arguments + 1] = word end
    for _, name in ipairs(content) do arguments[#arguments + 1] = name end
    local ran, result = pcall(dependencies.run_process, dependencies.tar, arguments, { cwd = project, env = { COPYFILE_DISABLE = "1" } }) -- macOS: no `._*` AppleDouble files in the archive
    dependencies.fs.remove(project .. "/RELEASE") -- also when tar could not even start
    if not ran then error(result, 0) end
    if result.code ~= 0 then
      context.print_error("hecate package: the archive was not written (" .. dependencies.tar .. " exited with " .. result.code .. "):\n"
        .. (result.stderr:gsub("%s+$", "")))
      return 1
    end
    local summed, sum = pcall(dependencies.sha256_file, output)
    if not summed then
      context.print_error("hecate package: cannot read the archive to checksum it: " .. tostring(type(sum) == "table" and sum.message or sum))
      return 1
    end
    local base = output:match("([^/\\]+)$") or output
    dependencies.fs.write(output .. ".sha256", sum .. "  " .. base .. "\n")
    context.emit({ archive = output, sha256 = sum, files = content },
      ("Wrote %s (%s) and %s.sha256"):format(output, sum:sub(1, 12) .. "...", output))
    return 0
  end)
end

--- Runs `hecate package` with the real file system, `tar` and the digest of the CLI.
---@param context hecate.cli.Context
---@return integer exit_code
function command.run(context)
  local reactor = require("hecate.reactor")
  local digest = require("hecate.cli.digest")
  ---@param path string
  ---@return string?
  local function read_file(path)
    if not reactor.fs.stat(path) then return nil end
    return (reactor.fs.read_file(path))
  end
  local windows = package.config:sub(1, 1) == "\\"
  local root = os.getenv("SystemRoot") or "C:\\Windows"
  return command.execute(context, {
    fs = {
      read = read_file,
      exists = function(path) return reactor.fs.stat(path) ~= nil end,
      write = function(path, text) reactor.fs.write_file(path, text) end,
      remove = function(path) pcall(reactor.fs.remove, path) end, -- absent is fine: the command removes `RELEASE` before and after
      list = function(path) return reactor.fs.list(path) end,
    },
    run = function(task) return reactor.run(task) end,
    run_process = function(program, args, options) return reactor.run_process(program, args, options) end,
    sha256_file = digest.sha256_file,
    tar = windows and (root .. "\\System32\\tar.exe") or "tar",
    windows = windows,
  })
end

return command
