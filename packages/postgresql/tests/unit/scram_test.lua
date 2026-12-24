-- SCRAM-SHA-256 (RFC 5802, RFC 7677): the published exchange, and every refusal. Needs `luasodium` (ADR 0030); skipped
-- visibly without it.
---@diagnostic disable: undefined-field  -- the errors of `pcall` are classes with `code` and `context`
local test = require("hecate.test")
local core = require("hecate.core")
local crypto = require("hecate.postgresql.crypto")
local scram = require("hecate.postgresql.scram")
local T = test.Case("PostgresqlScramTest")

local function with_library(fn)
  if not crypto.available() then
    print("SKIP: luasodium is not installed")
    return
  end
  fn()
end

-- RFC 7677, section 3.
local NONCE = "rOprNGfwEbeRWgbNEkqO"
local SERVER_FIRST = "r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096"
local CLIENT_FINAL = "c=biws,r=rOprNGfwEbeRWgbNEkqO%hvYDpWUa2RaTCAfuxFIlj)hNlF$k0,p=dHzbZapWIk4jUhN+Ute9ytag9zjfMHgsqmmiz7AndVQ="
local SERVER_FINAL = "v=6rriTRBi23WpRR/wtup+mMhUZUn/dB5nLTJRsjl95G4="

local function session() return scram.Session("pencil", { nonce = NONCE, username = "user" }) end

local function failure(self, fn, reason)
  local ok, err = pcall(fn)
  self:assert_false(ok)
  self:assert_equal("hecate.postgresql.AuthenticationError", err.code)
  self:assert_equal(reason, err.context.reason)
  self:assert_nil(err.message:find("pencil", 1, true))
end

function T:test_the_client_first_message_has_the_gs2_header_and_the_nonce()
  with_library(function()
    self:assert_equal("n,,n=user,r=" .. NONCE, session():first())
    self:assert_equal("n,,n=,r=abc", scram.Session("p", { nonce = "abc" }):first())
    self:assert_equal("n,,n=a=3Db=2Cc,r=abc", scram.Session("p", { nonce = "abc", username = "a=b,c" }):first())
  end)
end

function T:test_a_default_nonce_is_random_and_printable()
  with_library(function()
    local a, b = scram.Session("p"):first(), scram.Session("p"):first()
    self:assert_not_equal(a, b)
    self:assert_match("^n,,n=,r=[%w+/]+$", a)
  end)
end

function T:test_the_exchange_of_rfc_7677_gives_the_published_proof_and_verifies_the_server()
  with_library(function()
    local s = session()
    s:first()
    self:assert_equal(CLIENT_FINAL, s:final(SERVER_FIRST))
    s:verify(SERVER_FINAL)
  end)
end

function T:test_a_wrong_server_signature_is_not_verified()
  with_library(function()
    local s = session()
    s:first()
    s:final(SERVER_FIRST)
    failure(self, function() s:verify("v=" .. scram.base64_encode(string.rep("x", 32))) end, "server_not_verified")
    failure(self, function() s:verify("v=%%%") end, "server_not_verified")
    failure(self, function() s:verify("v=") end, "server_not_verified")
  end)
end

function T:test_a_server_error_in_the_final_message_is_a_scram_failure()
  with_library(function()
    local s = session()
    s:first()
    s:final(SERVER_FIRST)
    failure(self, function() s:verify("e=invalid-proof") end, "scram_failed")
  end)
end

function T:test_a_server_nonce_that_does_not_extend_the_client_nonce_is_refused()
  with_library(function()
    local s = session()
    s:first()
    failure(self, function() s:final("r=other,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096") end, "scram_failed")
    local t = session()
    t:first()
    failure(self, function() t:final("r=" .. NONCE .. ",s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096") end, "scram_failed")
  end)
end

function T:test_a_malformed_server_first_message_is_refused()
  with_library(function()
    for _, text in ipairs({ "", "garbage", "r=" .. NONCE .. "x,s=!!!!,i=4096", "r=" .. NONCE .. "x,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=0",
      "r=" .. NONCE .. "x,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=4096junk", "e=other-error" }) do
      local s = session()
      s:first()
      failure(self, function() s:final(text) end, "scram_failed")
    end
  end)
end

function T:test_an_iteration_count_over_the_limit_is_refused_before_any_work()
  with_library(function()
    local s = session()
    s:first()
    failure(self, function() s:final("r=" .. NONCE .. "x,s=W22ZaJ0SNY7soEsUEjb6gQ==,i=" .. (scram.MAX_ITERATIONS + 1)) end,
      "scram_failed")
  end)
end

function T:test_the_verifier_cannot_be_checked_before_the_proof_exists_and_the_password_is_dropped()
  with_library(function()
    local s = session()
    s:first()
    failure(self, function() s:verify(SERVER_FINAL) end, "scram_failed")
    s:final(SERVER_FIRST)
    failure(self, function() s:final(SERVER_FIRST) end, "scram_failed")
  end)
end

function T:test_base64_round_trips_and_refuses_what_is_not_canonical()
  for _, sample in ipairs({ "", "f", "fo", "foo", "foob", "fooba", "foobar", "\0\255\254" }) do
    self:assert_equal(sample, scram.base64_decode(scram.base64_encode(sample)))
  end
  self:assert_equal("Zm9vYg==", scram.base64_encode("foob"))
  self:assert_nil(scram.base64_decode("Zm9"))
  self:assert_nil(scram.base64_decode("Zm9v!A=="))
  self:assert_nil(scram.base64_decode("Z==="))
  self:assert_nil(scram.base64_decode("Zg=a"))
end

function T:test_the_password_must_be_a_string()
  with_library(function()
    self:assert_error(function() scram.Session(42) end, { class = core.ArgumentError })
  end)
end


function T:test_the_server_excerpt_in_a_scram_failure_is_cleaned_and_capped()
  with_library(function()
    local s = session()
    s:first()
    local ok, err = pcall(s.final, s, "e=bad\27[31m" .. string.rep("x", 1000))
    self:assert_false(ok)
    self:assert_nil(err.message:find("%c"))
    self:assert_true(#err.message < 700)
  end)
end

return core.finalise(T)
