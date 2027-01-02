---@diagnostic disable: param-type-mismatch, assign-type-mismatch, missing-fields
local test = require("hecate.test")
local core = require("hecate.core")
local security = require("hecate.security")
local T = test.Case("PasswordHashingTest")

-- The smallest cost of libsodium, so that the tests stay fast; the defaults are asserted separately.
local function cheap() return security.PasswordHashing({ passes = 1, memory = 8192 }) end

function T:test_a_password_is_verified_against_its_argon2id_hash()
  local hashing = cheap()
  local stored = hashing:hash("correct horse")
  self:assert_equal("$argon2id$", stored:sub(1, 10))
  self:assert_true(hashing:verify("correct horse", stored))
  self:assert_false(hashing:verify("wrong horse", stored))
end

function T:test_two_hashes_of_one_password_differ_by_their_salt()
  local hashing = cheap()
  self:assert_true(hashing:hash("secret") ~= hashing:hash("secret"))
end

function T:test_the_whole_password_counts_past_a_nul_byte()
  local hashing = cheap()
  local stored = hashing:hash("a\0b")
  self:assert_true(hashing:verify("a\0b", stored))
  self:assert_false(hashing:verify("a\0c", stored))
end

function T:test_the_defaults_are_two_passes_over_64_mebibytes()
  local stored = security.PasswordHashing():hash("secret")
  self:assert_true(stored:find("$m=65536,t=2,p=1$", 1, true) ~= nil)
end

function T:test_a_hash_that_cannot_be_read_verifies_nothing()
  local hashing = cheap()
  local stored = hashing:hash("secret")
  for _, unreadable in ipairs({ "", "secret", "$argon2id$", stored .. "\0", stored .. ("x"):rep(200) }) do
    self:assert_false(hashing:verify("secret", unreadable))
  end
end

function T:test_an_account_without_hash_verifies_nothing()
  self:assert_false(cheap():verify("secret", nil))
end

function T:test_a_hash_of_another_cost_needs_rehashing()
  local hashing = cheap()
  local stored = hashing:hash("secret")
  self:assert_false(hashing:needs_rehash(stored))
  self:assert_true(security.PasswordHashing({ passes = 2, memory = 8192 }):needs_rehash(stored))
  self:assert_true(security.PasswordHashing({ passes = 1, memory = 16384 }):needs_rehash(stored))
  self:assert_true(hashing:needs_rehash("not a hash"))
end

function T:test_a_password_too_long_is_not_hashed_and_verifies_nothing()
  local hashing = cheap()
  local longest = ("p"):rep(4096)
  local stored = hashing:hash(longest)
  self:assert_true(hashing:verify(longest, stored))
  self:assert_error(function() hashing:hash(longest .. "p") end, core.ArgumentError)
  self:assert_false(hashing:verify(longest .. "p", stored))
end

function T:test_invalid_arguments_are_refused_without_quoting_them()
  local hashing = cheap()
  for _, call in ipairs({
    function() hashing:hash(12345) end,
    function() hashing:verify(12345, "x") end,
    function() hashing:verify("secret", 12345) end,
    function() hashing:needs_rehash(12345) end,
  }) do
    local err = self:assert_error(call, core.ArgumentError)
    self:assert_nil(tostring(err):find("12345", 1, true))
  end
end

function T:test_invalid_options_are_refused()
  for _, options in ipairs({
    { passes = 0 }, { passes = 1.5 }, { memory = 1024 }, { memory = "64M" }, { threads = 2 }, "fast",
  }) do
    self:assert_error(function() security.PasswordHashing(options) end, core.ArgumentError)
  end
end

return T
