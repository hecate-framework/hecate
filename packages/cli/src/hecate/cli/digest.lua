-- The only SHA-256 interface of the CLI (ADR 0028): callers never require a hash rock. The rock behind it is chosen
-- in one place, `hecate.cli.internal.digest_backend`: today the `digest` rock (C, fast, streams files); another rock is a
-- change of that one module and of the rockspec (owner decision of 2026-11-23: no fallback for now).
global <const> require, type, io, assert, error, tostring

local core = require("hecate.core")
local backend = require("hecate.cli.internal.digest_backend")

---@class hecate.cli.Digest
---@field backend_name string  the rock in use, "digest"
---@field sha256 fun(data: string): string  64 lowercase hexadecimal characters
---@field sha256_file fun(path: string): string  the same for the content of a file; raises `hecate.core.Error` (`context.path`) when it cannot be read

--- Builds the interface over a backend: `{ name, sha256(data), sha256_file?(path) }`. A backend without
--- `sha256_file` is read whole.
---@param chosen hecate.cli.DigestBackend
---@return hecate.cli.Digest
local function using(chosen)
  local self = { backend_name = chosen.name }
  function self.sha256(data)
    assert(type(data) == "string", "digest.sha256: string expected")
    return chosen.sha256(data)
  end
  function self.sha256_file(path)
    local sum, message
    if chosen.sha256_file then
      sum, message = chosen.sha256_file(path)
    else
      local file
      file, message = io.open(path, "rb")
      if file then
        local data = file:read("a")
        file:close()
        sum = chosen.sha256(data)
      end
    end
    if not sum then
      error(core.Error({ message = "digest.sha256_file: " .. tostring(message), context = { path = path } }), 2)
    end
    return sum
  end
  return self
end

--- SHA-256 of the CLI over the backend installed. `using` builds the same interface over another backend (the
--- contract test runs every backend through it).
---@class hecate.cli.digest : hecate.cli.Digest
local M = using(backend.select())
M.using = using

return M
