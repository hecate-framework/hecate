---@diagnostic disable: param-type-mismatch, assign-type-mismatch, missing-fields
local test = require("hecate.test")
local core = require("hecate.core")
local json = require("hecate.json")
local security = require("hecate.security")
local jws = require("hecate.security.internal.jws")
local utils = require("luasodium.utils")
local auth = require("luasodium.crypto_auth")
local sign = require("luasodium.crypto_sign")
local T = test.Case("JwtVerifierTest")

local URL = utils.sodium_base64_VARIANT_URLSAFE_NO_PADDING
local function encode(bytes) return utils.sodium_bin2base64(bytes, URL) end
local function decode(text) return (utils.sodium_base642bin(text, URL)) end

local SECRET = ("k"):rep(32)
local PUBLIC, PRIVATE = sign.crypto_sign_seed_keypair(("s"):rep(32))
local NOW = 1800000000

local function claims(changes)
  local all = { iss = "https://issuer.example", aud = "orders", sub = "alice", exp = NOW + 60 }
  for name, value in pairs(changes or {}) do
    if value == false then all[name] = nil else all[name] = value end
  end
  return all
end

local function hmac(input) return auth.crypto_auth_hmacsha256(input, SECRET) end
local function ed25519(input) return sign.crypto_sign_detached(input, PRIVATE) end

-- A token signed by `signature`, from a header and a payload given as tables or as JSON text.
local function token(header, payload, signature)
  if type(header) == "table" then header = json.encode(header) end
  if type(payload) == "table" then payload = json.encode(payload) end
  local input = encode(header) .. "." .. encode(payload)
  return input .. "." .. encode((signature or hmac)(input))
end

local function signed(changes) return token({ alg = "HS256" }, claims(changes)) end

local function verifier(changes)
  local options = {
    algorithm = "HS256", key = SECRET, issuer = "https://issuer.example", audience = "orders",
    clock = function() return NOW end,
  }
  for name, value in pairs(changes or {}) do options[name] = value end
  return security.JwtVerifier(options)
end

function T:refused(reason, checked, value)
  self:assert_nil(checked:verify(value))
  local _, why = checked:_read(value)
  self:assert_equal(reason, why)
end

function T:test_a_signed_token_stands_for_the_principal_of_its_claims()
  local principal = assert(verifier():verify(signed({ scope = "orders.read  orders.write", name = "Alice" })))
  self:assert_equal("alice", principal.subject)
  self:assert_equal(2, #principal.scopes)
  self:assert_true(principal:has_scope("orders.write"))
  self:assert_equal("Alice", principal.claims.name)
end

function T:test_an_eddsa_token_is_verified_with_the_public_key()
  local checked = verifier({ algorithm = "EdDSA", key = PUBLIC })
  self:assert_equal("alice", assert(checked:verify(token({ alg = "EdDSA" }, claims(), ed25519))).subject)
  self:refused("signature", checked, token({ alg = "EdDSA" }, claims(), function() return ("\0"):rep(64) end))
end

function T:test_the_signature_of_rfc_8037_appendix_a_4_is_accepted()
  local key = decode("11qYAYKxCrfVS_7TyWQHOg7hcvPapiMlrwIaaPcHURo")
  local input = "eyJhbGciOiJFZERTQSJ9.RXhhbXBsZSBvZiBFZDI1NTE5IHNpZ25pbmc"
  local signature = decode("hgyY0il_MGCjP0JzlnLWG1PPOt7-09PGcvMg3AIbQR6dWbhijcNR4ki4iylGjg5BhVsPt9g7sVvpAr_MuM0KAg")
  self:assert_true(jws.signature_verifies("EdDSA", key, input, signature))
  self:assert_false(jws.signature_verifies("EdDSA", key, input .. "x", signature))
end

function T:test_the_algorithm_is_the_configured_one_never_that_of_the_header()
  self:refused("algorithm", verifier(), token({ alg = "none" }, claims(), function() return "" end))
  self:refused("algorithm", verifier(), token({ alg = "EdDSA" }, claims()))
  self:refused("algorithm", verifier(), token({ typ = "JWT" }, claims()))
  -- The public key of an EdDSA verifier used as an HMAC secret (RFC 8725, section 2.1).
  local confused = token({ alg = "HS256" }, claims(), function(input)
    return auth.crypto_auth_hmacsha256(input, PUBLIC)
  end)
  self:refused("algorithm", verifier({ algorithm = "EdDSA", key = PUBLIC }), confused)
end

function T:test_a_token_changed_after_signature_is_refused()
  local header, _, signature = signed():match("^([^.]*)%.([^.]*)%.([^.]*)$")
  local other = encode(json.encode(claims({ sub = "mallory" })))
  self:refused("signature", verifier(), header .. "." .. other .. "." .. signature)
  self:refused("signature", verifier(), header .. "." .. other .. ".")
  self:refused("signature", verifier({ key = ("j"):rep(32) }), signed())
end

function T:test_a_text_that_is_not_a_compact_jws_is_malformed()
  local good = signed()
  local header = encode('{"alg":"HS256"}')
  for _, value in ipairs({
    "", "a", "a.b", good .. ".x", "." .. good, good .. "=", good .. " ", "!!." .. good,
    encode("not json") .. ".e30.", encode('"HS256"') .. ".e30.", encode("[1]") .. ".e30.",
    header .. ".e30.YQ==", encode('{"alg":"HS256","alg":"HS256"}') .. ".e30.",
    ("a"):rep(9000),
  }) do
    self:refused("malformed", verifier(), value)
  end
  self:refused("malformed", verifier(), token({ alg = "HS256" }, "not json"))
  self:refused("malformed", verifier(), token({ alg = "HS256" }, "[1]"))
  self:refused("malformed", verifier(), token({ alg = "HS256" }, "null"))
end

function T:test_a_critical_header_parameter_is_not_understood_and_refuses_the_token()
  self:refused("malformed", verifier(), token({ alg = "HS256", crit = { "b64" }, b64 = false }, claims()))
end

function T:test_the_issuer_and_the_audience_are_those_expected()
  self:refused("issuer", verifier(), signed({ iss = "https://other.example" }))
  self:refused("issuer", verifier(), signed({ iss = false }))
  self:refused("audience", verifier(), signed({ aud = "billing" }))
  self:refused("audience", verifier(), signed({ aud = { "billing" } }))
  self:refused("audience", verifier(), signed({ aud = false }))
  self:assert_equal("alice", assert(verifier():verify(signed({ aud = { "billing", "orders" } }))).subject)
end

function T:test_a_token_is_valid_from_nbf_until_before_exp()
  self:refused("expired", verifier(), signed({ exp = NOW }))
  self:refused("claims", verifier(), signed({ exp = false }))
  self:refused("claims", verifier(), signed({ exp = "tomorrow" }))
  self:refused("claims", verifier(), signed({ nbf = "today" }))
  self:refused("claims", verifier(), signed({ iat = "today" }))
  self:refused("not_yet_valid", verifier(), signed({ nbf = NOW + 1 }))
  self:assert_equal("alice", assert(verifier():verify(signed({ nbf = NOW, exp = NOW + 0.5 }))).subject)
end

function T:test_the_leeway_allows_for_the_difference_of_the_clocks()
  local lenient = verifier({ leeway = 30 })
  self:assert_equal("alice", assert(lenient:verify(signed({ exp = NOW - 29, nbf = NOW + 30 }))).subject)
  self:refused("expired", lenient, signed({ exp = NOW - 30 }))
  self:refused("not_yet_valid", lenient, signed({ nbf = NOW + 31 }))
end

function T:test_the_subject_and_the_scope_have_their_types()
  self:refused("claims", verifier(), signed({ sub = false }))
  self:refused("claims", verifier(), signed({ sub = "" }))
  self:refused("claims", verifier(), signed({ sub = 7 }))
  self:refused("claims", verifier(), signed({ scope = { "orders.write" } }))
end

function T:test_the_type_of_the_header_is_checked_when_one_is_expected()
  local access = verifier({ type = "at+jwt" })
  for _, typ in ipairs({ "at+jwt", "AT+JWT", "application/at+jwt" }) do
    self:assert_equal("alice", assert(access:verify(token({ alg = "HS256", typ = typ }, claims()))).subject)
  end
  self:refused("type", access, signed())
  self:refused("type", access, token({ alg = "HS256", typ = "JWT" }, claims()))
end

function T:test_the_default_clock_is_that_of_the_system()
  local checked = security.JwtVerifier({
    algorithm = "HS256", key = SECRET, issuer = "https://issuer.example", audience = "orders",
  })
  self:assert_equal("alice", assert(checked:verify(signed({ exp = os.time() + 60 }))).subject)
  self:refused("expired", checked, signed({ exp = os.time() - 1 }))
end

function T:test_invalid_options_are_refused_without_quoting_the_key()
  for _, changes in ipairs({
    { algorithm = "none" }, { algorithm = "RS256" }, { key = "short-secret" }, { key = ("q"):rep(33) },
    { key = 12345 }, { issuer = "" }, { issuer = 1 }, { audience = "" }, { audience = { "a" } }, { type = "" },
    { leeway = -1 }, { leeway = "1" }, { leeway = math.huge }, { leeway = 0 / 0 }, { clock = 1 }, { keys = {} },
  }) do
    local err = self:assert_error(function() verifier(changes) end, core.ArgumentError)
    self:assert_nil(tostring(err):find("short-secret", 1, true))
    self:assert_nil(tostring(err):find("qqqq", 1, true))
  end
  self:assert_error(function() security.JwtVerifier("HS256") end, core.ArgumentError)
  self:assert_error(function() verifier():verify(nil) end, core.ArgumentError)
end

return T
