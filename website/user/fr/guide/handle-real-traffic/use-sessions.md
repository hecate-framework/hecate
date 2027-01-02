---
description: Connecter les utilisateurs avec des sessions côté serveur - routes d’inscription, de connexion et de déconnexion, cookie de session, Cache-Control no-store, filtre SessionAuthentication, protection entre origines et magasins de sessions.
order: 18
source_hash: d2ee9ce8684cb220
---

# Connecter les utilisateurs avec des sessions

*L’utilisateur a donné une fois le bon mot de passe. Comment la requête suivante dit-elle de qui elle vient, et comment se déconnecte-t-il ?*

Une [session](../../reference/glossary.md#security) est un état que le serveur conserve pour un utilisateur d’une requête
à l’autre. Le navigateur ne détient qu’un cookie portant un jeton aléatoire qui la désigne. Le serveur peut donc mettre
fin à une session sur-le-champ.

Utilisez les sessions pour une application web qu’un navigateur exécute. Pour un programme qui appelle votre API avec un
jeton délivré par un fournisseur d’identité, lisez plutôt [Accepter des jetons porteurs](use-bearer-tokens.md).

```mermaid
sequenceDiagram
    participant B as Browser
    participant A as API
    participant S as Session store
    B->>A: POST /session (name, password)
    A->>A: verify the password
    A->>S: put a new session
    A-->>B: 204, Set-Cookie
    B->>A: GET /me, Cookie
    A->>S: get the session
    A-->>B: 200
    B->>A: DELETE /session, Cookie
    A->>S: delete the session
    A-->>B: 204, cookie removed
```

## S’inscrire, se connecter, se déconnecter

Voici le cycle complet, avec des comptes conservés dans une table.
[Le hachage des mots de passe](hash-passwords.md) est la page qui précède celle-ci.

<!-- example: packages/security/examples/hecate.security.Sessions.lua -->
```lua
-- Sign-up, login and logout with server-side sessions behind a cookie.
local core = require("hecate.core")
local hecate = require("hecate")
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local schema = require("hecate.schema")
local security = require("hecate.security")

local hashing = security.PasswordHashing()
local sessions = security.Sessions({ store = security.MemorySessionStore() })
local signed_in = security.SessionAuthentication({ sessions = sessions })

local accounts = {} -- name to hash; a relation of your database

-- `max_length` counts characters: 1024 of them are at most 4096 bytes, the
-- longest password that is hashed.
local Credentials = schema.object({
  name = schema.string({ min_length = 1, max_length = 100 }),
  password = schema.string({ min_length = 12, max_length = 1024 }),
})

-- A response that sets the session cookie and that nothing may cache.
local function with_cookie(cookie)
  local response = http.Response(204)
  response:set_cookie(cookie)
  response.fields:set("Cache-Control", "no-store")
  return response
end

-- No filter here: these routes are for visitors who have no session yet.
local public = hecate.routes("public")

public:post("/accounts", {
  name = "account.create",
  content = { ["application/json"] = Credentials },
  action = function(request)
    local input = request.content
    local stored = hashing:hash(input.password)
    -- Check after hashing: `hash` suspends, and another request may have
    -- taken the name meanwhile.
    if accounts[input.name] then return hecate.problem.Conflict() end
    accounts[input.name] = stored
    return hecate.respond(201)
  end,
})

public:post("/session", {
  name = "session.start",
  content = { ["application/json"] = Credentials },
  action = function(request)
    local input = request.content
    local stored = accounts[input.name]
    if not hashing:verify(input.password, stored) then
      return hecate.problem.Unauthorized({
        fields = { ["WWW-Authenticate"] = "Cookie" },
      })
    end
    if hashing:needs_rehash(stored) then
      local renewed = hashing:hash(input.password)
      -- `hash` suspends: do not write over a password changed meanwhile.
      if accounts[input.name] == stored then accounts[input.name] = renewed end
    end
    local principal = security.Principal({ subject = input.name })
    return with_cookie(sessions:start(request, principal))
  end,
})

public:delete("/session", {
  name = "session.finish",
  action = function(request) return with_cookie(sessions:finish(request)) end,
})

-- Every route of this module needs a live session.
local private = hecate.routes("private", { filters = { signed_in } })

private:get("/me", {
  name = "account.me",
  action = function(request)
    return { name = request.principal.subject }
  end,
})

reactor.run(function()
  local serve = hecate.Application({ routes = { public, private } }):boot()

  local function ask(method, target, fields, content)
    fields = fields or {}
    if content then fields["Content-Type"] = "application/json" end
    return serve(http.Request({
      method = method, target = target, fields = http.Fields(fields),
      content = content and json.encode(content),
    }))
  end

  local ada = { name = "ada", password = "correct horse battery" }
  print(ask("POST", "/accounts", nil, ada).status)
  -- Prints: 201

  local wrong = { name = "ada", password = "not the password" }
  print(ask("POST", "/session", nil, wrong).status)
  -- Prints: 401

  local login = ask("POST", "/session", nil, ada)
  print(login.status, login.fields:get("Cache-Control"))
  -- Prints: 204	no-store
  local set_cookie = login.fields:get_all("Set-Cookie")[1]
  print((set_cookie:gsub("=[^;]+", "=...", 1)))
  -- Prints: __Host-session=...; Path=/; Secure; HttpOnly; SameSite=Lax

  -- A browser sends the name and the value back.
  local cookie = set_cookie:match("^[^;]+")
  print(ask("GET", "/me", { Cookie = cookie }).content)
  -- Prints: {"name":"ada"}
  print(ask("GET", "/me").status)
  -- Prints: 401

  -- A page of another origin cannot log the user out.
  local forged = ask("DELETE", "/session", {
    Cookie = cookie, Origin = "https://evil.example",
    ["Sec-Fetch-Site"] = "cross-site",
  })
  print(forged.status)
  -- Prints: 403

  print(ask("DELETE", "/session", { Cookie = cookie }).status)
  -- Prints: 204
  print(ask("GET", "/me", { Cookie = cookie }).status)
  -- Prints: 401
end)
```

Les éléments sont les suivants.

- `security.Sessions` ouvre, lit et termine les sessions, au-dessus d’un *magasin* (*store*) qui les conserve.
- `sessions:start(request, principal)` renvoie le cookie à poser. Un
  [principal](../../reference/glossary.md#security) est l’identité sous laquelle une requête est authentifiée. N’appelez
  `start` qu’après avoir vérifié le mot de passe.
- `sessions:finish(request)` termine la session et renvoie le cookie qui la retire du navigateur.
- `security.SessionAuthentication` est un [filtre](filters.md), du code qui s’exécute autour d’une action. Il renseigne
  `request.principal`, et répond `401` sans session en cours de validité.

Marquez les réponses de connexion et de déconnexion `Cache-Control: no-store`, comme le fait l’exemple. Rien ne doit
garder une copie d’une réponse qui porte un cookie de session. Le paquet ne pose pas ce champ à votre place.

## Protéger des routes

Donnez le filtre aux modules de routes qui exigent un utilisateur connecté. Les routes publiques, dont l’inscription et la
connexion, restent dans un module qui ne l’a pas.

Une route qui déclare sa propre liste `filters` *remplace* les filtres par défaut de son module. Inscrivez-y de nouveau
le filtre de session, sinon la route n’est plus protégée.

Passez `optional = true` pour laisser une requête sans session passer en anonyme. `request.principal` vaut alors `nil`.

## Le cookie et sa durée

Le cookie est `__Host-session`, avec `Secure`, `HttpOnly` et `SameSite=Lax`. Il contient le jeton et rien d’autre. Un
navigateur n’envoie un cookie `Secure` que par HTTPS : [mettez donc en place TLS](../ship-it/http-limits-timeouts-and-tls.md).

Une session se termine après 30 minutes sans requête, ou 12 heures après son ouverture. Changez ces durées avec
`idle_timeout` et `lifetime`, en secondes. `same_site = "Strict"` et `cookie_name` sont aussi des options. Gardez le
préfixe `__Host-` : sans lui, un sous-domaine voisin peut implanter un cookie.

Ouvrir une session termine celle avec laquelle la requête est arrivée. Une connexion ne réutilise jamais une session.

## Les requêtes venues d’autres origines

Un navigateur envoie un cookie quel que soit l’auteur de la page qui émet la requête. C’est pourquoi `start`, `finish` et
le filtre répondent `403` à une requête venue d’une autre *origine* (schéma, hôte et port), sauf si sa méthode est `GET`,
`HEAD` ou `OPTIONS`. Faites en sorte que ces trois méthodes ne modifient rien.

La vérification lit les champs `Sec-Fetch-Site` et `Origin` qu’envoient les navigateurs. Une requête sans aucun des deux
passe : elle ne vient pas d’un navigateur. Aucun jeton anti-contrefaçon n’est requis ni émis.

Une interface (*front end*) servie depuis une autre origine doit être nommée :

```lua
local sessions = security.Sessions({
  store = security.MemorySessionStore(),
  trusted_origins = { "https://app.example" },
})
```

Cette interface a aussi besoin de [CORS](filters.md#answer-cors-with-a-filter), pour être autorisée à lire les réponses.

## Plusieurs processus demandent un magasin à vous

`security.MemorySessionStore` conserve les sessions dans un seul processus. Elles sont perdues quand il s’arrête, et un
autre [worker](../ship-it/multi-process-serving.md) ne les voit pas. Il contient au plus 10000 sessions et 10 pour un
même utilisateur, et retire d’abord la moins récemment utilisée.

Avec plusieurs processus, écrivez un magasin au-dessus d’une base de données partagée. C’est un objet à quatre méthodes :

| Méthode | Rôle |
|---|---|
| `get(id)` | renvoie l’enregistrement, ou `nil` |
| `put(id, record)` | conserve l’enregistrement |
| `touch(id, seen_at)` | met à jour `seen_at` d’un enregistrement existant ; n’en crée jamais |
| `delete(id)` | retire l’enregistrement |

Les méthodes peuvent suspendre. L’`id` est un SHA-256 du jeton, de sorte que la lecture du magasin ne donne pas de cookie
utilisable. Mettre fin à toutes les sessions d’un utilisateur n’est pas réalisé.

## Ce qui est journalisé

Les refus et les ouvertures de session sont des
[enregistrements](../make-it-serious/log-structured-records.md) du journaliseur par défaut. Leurs codes sont
`hecate.security.session_started`, `authentication_refused`, `authorisation_refused` et `request_refused` (les trois
derniers sous le même préfixe `hecate.security.`). Ils ne contiennent aucun identifiant secret. Ils contiennent le sujet
quand il est connu : prenez un identifiant opaque comme sujet si le vôtre est une donnée personnelle.

## Pour aller plus loin

- [Autoriser les requêtes](authorise-requests.md) : être connecté n’est pas la même chose qu’être autorisé.
- [Accepter des jetons porteurs](use-bearer-tokens.md) : l’authentification pour les programmes.
- La [référence de code](../../reference/security/index.md) de `hecate.security`.
