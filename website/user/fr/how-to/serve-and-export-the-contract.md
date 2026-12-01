---
description: Servir le document OpenAPI 3.1 d’une application, l’exporter en JSON depuis le code et le contrôler avec hecate.openapi - l’option openapi, ses défauts et les règles du contrôle.
hecate: "0.x"
lua: "5.5"
order: 20
source_revision: 127cb3d2f023c24467492b8959dd7bc7bc0390d7
---

# Servir et exporter le contrat

Le [contrat](../reference/glossary.md) d’une application est le document OpenAPI 3.1 que `hecate.openapi` assemble à
partir de sa table de routes. Ce guide est écrit pour hecate 0.x et Lua 5.5, et suppose que vous savez
[acheminer les requêtes](route-requests.md). Chaque route doit avoir un `name` explicite : il devient l’`operationId`.

## Le servir

Donnez l’option `openapi` à `hecate.kernel.Application`. `info` est obligatoire.

```lua
local kernel = require("hecate.kernel")

local app = kernel.Application({
  routes = { health },
  openapi = { info = { title = "Shop", version = "1.0.0" } },
})
```

Le document est servi par `GET /openapi.json`, par défaut uniquement dans l’environnement `development` de la
configuration. Définissez `enabled = true` ou `false` pour le modifier, et `path` ou `name` pour déplacer la route. La
route ne fait pas partie du document, et le document est construit à la première requête, puis conservé.

## L’exporter

`Application:contract(pretty?)` renvoie le texte JSON du document d’une application démarrée, servi ou non. La sortie
est canonique (ordre des membres de la RFC 8785) : des contrats égaux donnent des octets égaux, et la différence entre
deux exports est stable.

```lua
app:boot()
local file = assert(io.open("openapi.json", "wb"))
file:write(app:contract(true))
file:close()
```

L’appeler avant `boot`, ou sans l’option `openapi`, lève `hecate.kernel.ModuleError` (`not_booted`, `no_contract`). La
commande `hecate contract export` enveloppera cet appel. Seul le JSON est écrit dans la version 0.1.0.

## Connaître les limites

Un segment générique `{rest...}` du routeur est documenté comme le paramètre de chemin `{rest}` : OpenAPI n’a pas de
segment générique, le document ne dit donc pas que le paramètre couvre plusieurs segments. Un corps de requête est
obligatoire, sauf si la route définit `content_optional = true`.

## Contrôler et comparer

`openapi.lint(document)` renvoie des constats triés par chemin et par règle : des erreurs (`operation-id-missing`,
`response-description-missing`, `response-undocumented`) et des avertissements (`description-missing`,
`example-missing`, `tag-unused`). `openapi.diff(old, new)` énumère les changements entre deux documents et marque ceux
qui sont incompatibles. Les deux prennent des documents décodés (`hecate.json.decode`).
