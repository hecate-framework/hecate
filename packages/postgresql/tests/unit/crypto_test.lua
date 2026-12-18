-- The cryptographic seam: HMAC-SHA-256 and PBKDF2 against published vectors. They need `luasodium` (ADR 0030) and are
-- skipped visibly where it is not installed.
---@diagnostic disable: undefined-field  -- the errors of `pcall` are classes with `code` and `context`
local test = require("hecate.test")
local core = require("hecate.core")
local crypto = require("hecate.postgresql.crypto")
local T = test.Case("PostgresqlCryptoTest")

local function with_library(self, fn)
  if not crypto.available() then
    print("SKIP: luasodium is not installed")
    return
  end
  fn()
end

function T:test_hmac_sha256_matches_rfc_4231_case_2()
  with_library(self, function()
    self:assert_equal("5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843",
      crypto.hex(crypto.hmac_sha256("Jefe", "what do ya want for nothing?")))
  end)
end

function T:test_hmac_sha256_hashes_a_key_longer_than_a_block_first()
  with_library(self, function()
    self:assert_equal("60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54",
      crypto.hex(crypto.hmac_sha256(string.rep("\xaa", 131), "Test Using Larger Than Block-Size Key - Hash Key First")))
  end)
end

function T:test_pbkdf2_sha256_matches_the_published_vectors()
  with_library(self, function()
    self:assert_equal("120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b",
      crypto.hex(crypto.pbkdf2_sha256("password", "salt", 1)))
    self:assert_equal("ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43",
      crypto.hex(crypto.pbkdf2_sha256("password", "salt", 2)))
    self:assert_equal("c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a",
      crypto.hex(crypto.pbkdf2_sha256("password", "salt", 4096)))
  end)
end

function T:test_pbkdf2_refuses_a_bad_iteration_count()
  with_library(self, function()
    self:assert_error(function() crypto.pbkdf2_sha256("p", "s", 0) end, { class = core.ArgumentError })
    self:assert_error(function() crypto.pbkdf2_sha256("p", "s", 1.5) end, { class = core.ArgumentError })
  end)
end

function T:test_equal32_compares_in_constant_time_and_refuses_other_lengths()
  with_library(self, function()
    local a = string.rep("a", 32)
    self:assert_true(crypto.equal32(a, a))
    self:assert_false(crypto.equal32(a, string.rep("b", 32)))
    self:assert_false(crypto.equal32(a, "short"))
  end)
end

function T:test_a_missing_library_is_a_clear_authentication_error()
  local real = package.loaded["luasodium"]
  crypto.set_provider(nil)
  package.loaded["luasodium"] = nil
  local searchers = package.searchers
  package.searchers = {}
  local ok, err = pcall(crypto.sha256, "x")
  package.searchers = searchers
  package.loaded["luasodium"] = real
  self:assert_false(ok)
  self:assert_equal("hecate.postgresql.AuthenticationError", err.code)
  self:assert_equal("missing_crypto_library", err.context.reason)
end

return core.finalise(T)
