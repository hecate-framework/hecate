-- Micro-benchmark: what authentication adds to a request: the verification of a JSON Web Token (HS256, EdDSA) and the
-- reading of a session from the memory store. No server; password hashing is left out, its cost is chosen.
-- Usage: lua packages/security/benchmarks/authentication.lua   (from the repository root, json built and installed)
global <const> package, os, string, print, require, assert, ipairs
for _, name in ipairs({ "core", "reactor", "net", "log", "json", "http", "router", "schema", "container", "config",
  "openapi", "kernel", "security" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(name, name) .. package.path
end
local json = require("hecate.json")
local http = require("hecate.http")
local security = require("hecate.security")
local utils = require("luasodium.utils")
local auth = require("luasodium.crypto_auth")
local sign = require("luasodium.crypto_sign")

local function encode(bytes) return utils.sodium_bin2base64(bytes, utils.sodium_base64_VARIANT_URLSAFE_NO_PADDING) end

local function measure(label, count, body)
  local start = os.clock()
  for _ = 1, count do body() end
  print(string.format("%-34s %9.0f /s", label, count / (os.clock() - start)))
end

local claims = json.encode({ iss = "issuer", aud = "orders", sub = "ada", scope = "orders.read orders.write",
  exp = os.time() + 3600 })

local function verifier(algorithm, key, signature)
  local input = encode(json.encode({ alg = algorithm })) .. "." .. encode(claims)
  local token = input .. "." .. encode(signature(input))
  local checked = security.JwtVerifier({ algorithm = algorithm, key = key, issuer = "issuer", audience = "orders" })
  assert(checked:verify(token))
  return function() return checked:verify(token) end
end

local secret = ("k"):rep(32)
local public, private = sign.crypto_sign_seed_keypair(("s"):rep(32))
measure("verify a HS256 token", 20000, verifier("HS256", secret, function(input)
  return auth.crypto_auth_hmacsha256(input, secret)
end))
measure("verify an EdDSA token", 5000, verifier("EdDSA", public, function(input)
  return sign.crypto_sign_detached(input, private)
end))

local sessions = security.Sessions({ store = security.MemorySessionStore() })
local request = http.Request({ method = "GET", target = "/", fields = http.Fields() })
local cookie = sessions:start(request, security.Principal({ subject = "ada", scopes = { "orders.read" } }))
request.fields:add("Cookie", cookie.name .. "=" .. cookie.value)
assert(sessions:principal(request))
measure("read the session of a request", 20000, function() return sessions:principal(request) end)
