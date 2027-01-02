-- Bearer tokens that are JSON Web Tokens: one filter, one verifier.
local hecate = require("hecate")
local http = require("hecate.http")
local json = require("hecate.json")
local security = require("hecate.security")
local auth = require("luasodium.crypto_auth")
local utils = require("luasodium.utils")

-- The shared secret of `HS256`: exactly 32 bytes. Read yours from a secret
-- of the configuration, never from the source.
local secret = ("k"):rep(32)

local tokens = security.JwtVerifier({
  algorithm = "HS256",
  key = secret,
  issuer = "https://auth.example",
  audience = "bookshelf",
})

local authentication = security.BearerAuthentication({
  realm = "bookshelf",
  verify = function(token) return tokens:verify(token) end,
})

local account = hecate.routes("account", { filters = { authentication } })

account:get("/me", {
  name = "account.me",
  action = function(request)
    return { subject = request.principal.subject }
  end,
})

-- The package signs nothing: the issuer does. This stands in for the issuer.
local function issue(claims)
  local function encode(bytes)
    return (utils.sodium_bin2base64(bytes,
      utils.sodium_base64_VARIANT_URLSAFE_NO_PADDING))
  end
  local input = encode(json.encode({ alg = "HS256", typ = "JWT" }))
    .. "." .. encode(json.encode(claims))
  return input .. "." .. encode(auth.crypto_auth_hmacsha256(input, secret))
end

local serve = hecate.Application({ routes = { account } }):boot()

local function ask(token)
  local fields = {}
  if token then fields.Authorization = "Bearer " .. token end
  return serve(http.Request({
    method = "GET", target = "/me", fields = http.Fields(fields),
  }))
end

local claims = {
  iss = "https://auth.example", aud = "bookshelf", sub = "ada",
  exp = os.time() + 300,
}

local response = ask(issue(claims))
print(response.status, response.content)
-- Prints: 200	{"subject":"ada"}

response = ask(nil)
print(response.status, response.fields:get("WWW-Authenticate"))
-- Prints: 401	Bearer realm="bookshelf"

claims.exp = os.time() - 1
response = ask(issue(claims))
print(response.status, response.fields:get("WWW-Authenticate"))
-- Prints: 401	Bearer realm="bookshelf", error="invalid_token"
