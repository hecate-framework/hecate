---
description: Authentifier des requêtes par jetons porteurs et vérifier des JSON Web Tokens avec JwtVerifier - le filtre BearerAuthentication, ses défis, les clés HS256 et EdDSA, les revendications obligatoires et ce qui n’est pas pris en charge.
order: 19
source_hash: 1d0696e6cfd8dcd2
---

# Accepter des jetons porteurs

*Un programme appelle l’API avec un jeton qu’un fournisseur d’identité lui a remis. Comment savoir que le jeton est authentique, et à qui il est ?*

Un *jeton porteur* (*bearer token*, RFC 6750) est une chaîne qui prouve à elle seule qui est l’appelant : quiconque la
détient peut s’en servir. Le client l’envoie dans `Authorization: Bearer <token>`. Ne l’envoyez que par HTTPS.

hecate partage le travail en deux. Un filtre, du code qui s’exécute autour de l’action, lit le champ et répond aux
erreurs du protocole. Un *vérificateur* (*verifier*), une fonction que vous lui donnez, transforme le jeton en un
[principal](../../reference/glossary.md#security) (l’identité authentifiée), ou en `nil` pour le refuser.

`hecate.security` a besoin de [libsodium](../start/install-hecate.md#libsodium-for-hecatesecurity) pour la vérification
des jetons.

## Vérifier un JSON Web Token

Un JSON Web Token (JWT, RFC 7519) est un ensemble signé de
[revendications](../../reference/glossary.md#security) (*claims*), des affirmations sur l’appelant.
`security.JwtVerifier` le contrôle.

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

Le vérificateur prend un algorithme et une clé dans *votre* code, jamais dans le jeton.

| `algorithm` | `key` (exactement 32 octets) |
|---|---|
| `"HS256"` | le secret partagé avec l’émetteur |
| `"EdDSA"` | la clé publique Ed25519 de l’émetteur |

Une JSON Web Key donne une clé encodée en base64url : décodez-la d’abord.

Un jeton n’est accepté que si tout ceci est vrai :

- sa signature est juste et son `alg` est celui de la configuration ;
- `iss` est votre `issuer` et `aud` désigne votre `audience` ;
- `exp` est présent et dans le futur ;
- `sub` est présent : il devient `principal.subject` ;
- `nbf`, quand il est présent, est dans le passé ;
- il n’a pas d’en-tête `crit` et fait au plus 8192 octets.

La revendication `scope`, séparée par des espaces, devient `principal.scopes`, et la charge utile entière devient
`principal.claims`. Pour les jetons d’accès OAuth, donnez aussi `type = "at+jwt"` (RFC 9068). `leeway` accepte quelques
secondes d’écart entre les horloges ; par défaut, aucune.

Un jeton refusé est journalisé avec sa raison, comme `expired` ou `audience`, et jamais avec son texte. Le client ne voit
que `invalid_token`.

## Ce que reçoit le client

| Requête | Statut | Erreur de `WWW-Authenticate` |
|---|---|---|
| aucun identifiant porteur | `401` | aucune |
| champ mal formé ou répété | `400` | `invalid_request` |
| jeton que le vérificateur refuse | `401` | `invalid_token` |

Le jeton n’est lu que dans le champ, jamais dans la chaîne de requête ni dans un formulaire. Avec `optional = true`, une
requête sans jeton passe en anonyme. Un jeton refusé ne passe jamais.

## Utiliser une autre sorte de jeton

`verify(token, request)` peut faire tout ce qui aboutit à un principal ou à `nil`, comme la recherche d’un jeton opaque.
Elle peut suspendre. Tout autre résultat, ou une erreur, donne un `500`, et la requête ne passe pas. Ne mettez pas le
jeton dans un message d’erreur : celui-ci est journalisé.

## Ce qui n’est pas pris en charge

- `RS256` et `ES256`, qu’emploient de nombreux fournisseurs d’identité. Leurs jetons sont refusés.
- La rotation des clés par `kid` ou par un ensemble JWK : un vérificateur a une seule clé.
- La signature de jetons : le paquet ne fait que vérifier.
- La révocation d’un jeton avant son `exp`. Gardez des jetons de courte durée, ou utilisez les
  [sessions](use-sessions.md).

## Pour aller plus loin

- [Autoriser les requêtes](authorise-requests.md) : ce que ce principal a le droit de faire.
- [Configurer une application](../make-it-serious/configure-an-application.md) : garder la clé dans une clé secrète.
- La [référence de code](../../reference/security/index.md) de `hecate.security`.
