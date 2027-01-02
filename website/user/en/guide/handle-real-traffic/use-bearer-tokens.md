---
description: Authenticate requests with bearer tokens and verify JSON Web Tokens with JwtVerifier - the BearerAuthentication filter, its challenges, HS256 and EdDSA keys, required claims and what is not supported.
order: 19
---

# Accept bearer tokens

*A program calls the API with a token that an identity provider gave it. How do I know the token is real, and whose it is?*

A *bearer token* (RFC 6750) is a string that proves by itself who the caller is: whoever holds it may use it. The client
sends it in `Authorization: Bearer <token>`. Send it over HTTPS only.

hecate splits the work in two. A filter, code that runs around the action, reads the field and answers the protocol
errors. A *verifier*, a function you give it, turns the token into a
[principal](../../reference/glossary.md#security) (the authenticated identity), or into `nil` to refuse it.

`hecate.security` needs [libsodium](../start/install-hecate.md#libsodium-for-hecatesecurity) for the verification of
tokens.

## Verify a JSON Web Token

A JSON Web Token (JWT, RFC 7519) is a signed set of
[claims](../../reference/glossary.md#security), statements about the caller. `security.JwtVerifier` checks it.

<!-- example: packages/security/examples/hecate.security.BearerAuthentication.lua -->
```lua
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
```

The verifier takes one algorithm and one key from *your* code, never from the token.

| `algorithm` | `key` (exactly 32 bytes) |
|---|---|
| `"HS256"` | the secret shared with the issuer |
| `"EdDSA"` | the Ed25519 public key of the issuer |

A JSON Web Key gives a key base64url encoded: decode it first.

A token is accepted only if all of this holds:

- its signature is right and its `alg` is the configured one;
- `iss` is your `issuer` and `aud` names your `audience`;
- `exp` is present and in the future;
- `sub` is present: it becomes `principal.subject`;
- `nbf`, when present, is in the past;
- it has no `crit` header and is at most 8192 bytes.

The space-separated `scope` claim becomes `principal.scopes`, and the whole payload becomes `principal.claims`. For OAuth
access tokens, also give `type = "at+jwt"` (RFC 9068). `leeway` accepts some seconds of difference between clocks; the
default is none.

A refused token is logged with its reason, such as `expired` or `audience`, and never with its text. The client only
sees `invalid_token`.

## What the client receives

| Request | Status | `WWW-Authenticate` error |
|---|---|---|
| no bearer credential | `401` | none |
| malformed or repeated field | `400` | `invalid_request` |
| token the verifier refuses | `401` | `invalid_token` |

The token is read from the field only, never from the query or a form. With `optional = true`, a request without token
passes as anonymous. A refused token never passes.

## Use another kind of token

`verify(token, request)` can do anything that ends in a principal or `nil`, such as a lookup of an opaque token. It may
suspend. Any other result, or an error, gives a `500`, and the request does not pass. Do not put the token in an error
message: it is logged.

## What is not supported

- `RS256` and `ES256`, which many identity providers use. Their tokens are refused.
- Key rotation by `kid` or a JWK set: one verifier has one key.
- Signing tokens: the package only verifies.
- Revoking a token before its `exp`. Keep tokens short-lived, or use [sessions](use-sessions.md).

## Going further

- [Authorise requests](authorise-requests.md): what this principal may do.
- [Configure an application](../make-it-serious/configure-an-application.md): keep the key in a secret key.
- The [code reference](../../reference/security/index.md) of `hecate.security`.
