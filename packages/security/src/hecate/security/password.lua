-- Password hashing with argon2id of libsodium (ADR 0030, ADR 0039).
global <const> require, type, pairs, error, pcall, math, package

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local pwhash = require("luasodium.crypto_pwhash")

-- The longest password that is hashed, in bytes: far above what a person types, and a bound on what one request makes
-- the server copy and hash.
local LONGEST = 4096

---@class hecate.security.PasswordHashingOptions
---@field passes? integer  number of passes over the memory, t of RFC 9106 (default 2)
---@field memory? integer  memory of one hash in bytes (default 67108864, 64 MiB)

--- Hashes passwords with argon2id and verifies them, on a thread of the pool (`reactor.offload`), so that the reactor
--- goes on serving meanwhile.
---@class hecate.security.PasswordHashing
---@field private _passes integer
---@field private _memory integer
---@overload fun(options?: hecate.security.PasswordHashingOptions): hecate.security.PasswordHashing
local PasswordHashing = core.class("PasswordHashing")

local OPTIONS = { passes = true, memory = true }

---@param message string
---@param level? integer
local function refuse(message, level)
  error(core.ArgumentError("hecate.security.PasswordHashing: " .. message), level or 3)
end

---@param value any
---@param default integer
---@param lowest integer
---@param highest integer
---@param name string
---@return integer
local function integer_option(value, default, lowest, highest, name)
  if value == nil then return default end
  if math.type(value) ~= "integer" or value < lowest or value > highest then
    refuse(("%s must be an integer from %d to %d"):format(name, lowest, highest), 5)
  end
  return value
end

--- Builds the hashing of an application.
---
--- Raises `hecate.core.ArgumentError` for an unknown option or a cost that libsodium does not accept.
---@param options? hecate.security.PasswordHashingOptions
function PasswordHashing:init(options)
  if options == nil then options = {} end
  if type(options) ~= "table" then refuse("options must be a table, got " .. type(options)) end
  for key in pairs(options) do
    if not OPTIONS[key] then refuse("unknown option (valid: passes, memory)") end
  end
  self._passes = integer_option(options.passes, pwhash.crypto_pwhash_OPSLIMIT_INTERACTIVE,
    pwhash.crypto_pwhash_OPSLIMIT_MIN, pwhash.crypto_pwhash_OPSLIMIT_MAX, "passes")
  self._memory = integer_option(options.memory, pwhash.crypto_pwhash_MEMLIMIT_INTERACTIVE,
    pwhash.crypto_pwhash_MEMLIMIT_MIN, pwhash.crypto_pwhash_MEMLIMIT_MAX, "memory")
end

-- The two functions below run on a thread of the pool, in a Lua state of their own (no upvalue allowed). That state
-- searches `LUA_PATH` and `LUA_CPATH` only; a project whose rocks are on `package.path` alone (`hecate test`) gets the
-- search paths of the caller when the module is not found.
local function hash_on_pool(path, cpath, password, passes, memory)
  local found, sodium = pcall(require, "luasodium.crypto_pwhash")
  if not found then
    package.path, package.cpath = path, cpath
    sodium = require("luasodium.crypto_pwhash")
  end
  return sodium.crypto_pwhash_str(password, passes, memory)
end

local function verify_on_pool(path, cpath, stored, password)
  local found, sodium = pcall(require, "luasodium.crypto_pwhash")
  if not found then
    package.path, package.cpath = path, cpath
    sodium = require("luasodium.crypto_pwhash")
  end
  return sodium.crypto_pwhash_str_verify(stored, password) == true
end

--- Hashes a password with a new random salt.
---
--- The result is the string format of libsodium (`$argon2id$...`, under 128 characters), which carries the salt and the
--- cost: store it as it is. Raises `hecate.core.ArgumentError` for a password that is not a string of at most 4096
--- bytes, `hecate.core.Error` when libsodium cannot hash (not enough memory) and `hecate.reactor.OffloadError` when the
--- library cannot be loaded.
---
--- Complexity: time O(t m), space O(m)
--- t number of passes, m memory of one hash
---@async
---@param password string
---@return string stored
function PasswordHashing:hash(password)
  if type(password) ~= "string" then refuse("password must be a string, got " .. type(password)) end
  if #password > LONGEST then refuse(("password is longer than %d bytes"):format(LONGEST)) end
  local stored = reactor.offload(hash_on_pool, package.path, package.cpath, password, self._passes, self._memory)
  if not stored then error(core.Error("hecate.security.PasswordHashing: the password could not be hashed"), 2) end
  return stored
end

--- Tells whether a password is the one a hash was made from.
---
--- `stored` is nil for an account that does not exist or has no password: the call then costs one hash and answers
--- false, so that the time of a refusal does not tell which accounts exist. A string that is not such a hash, and a
--- password longer than 4096 bytes, answer false.
---
--- Complexity: time O(t m), space O(m)
--- t number of passes, m memory of one hash (those of `stored`)
---@async
---@param password string
---@param stored string?
---@return boolean
function PasswordHashing:verify(password, stored)
  if type(password) ~= "string" then refuse("password must be a string, got " .. type(password)) end
  if stored ~= nil and type(stored) ~= "string" then refuse("stored must be a string or nil, got " .. type(stored)) end
  if #password > LONGEST then return false end
  if stored == nil then
    self:hash(password)
    return false
  end
  -- libsodium reads a C string of fewer than STRBYTES characters: a longer one or one with a NUL byte is not its own.
  if #stored >= pwhash.crypto_pwhash_STRBYTES or stored:find("\0", 1, true) then return false end
  return reactor.offload(verify_on_pool, package.path, package.cpath, stored, password)
end

--- Tells whether a hash was made with another cost than this one (or is not a hash), and should be made again from the
--- password at the next successful verification. Does not suspend.
---
--- Complexity: time O(1), space O(1)
---@param stored string
---@return boolean
function PasswordHashing:needs_rehash(stored)
  if type(stored) ~= "string" then refuse("stored must be a string, got " .. type(stored)) end
  if #stored >= pwhash.crypto_pwhash_STRBYTES or stored:find("\0", 1, true) then return true end
  return pwhash.crypto_pwhash_str_needs_rehash(stored, self._passes, self._memory) ~= false
end

return core.finalise(PasswordHashing)
