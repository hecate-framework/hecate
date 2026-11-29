---
description: Servir le document OpenAPI 3.1 d’une application, l’exporter en JSON depuis le code et le contrôler avec hecate.openapi - l’option openapi, ses valeurs par défaut et les règles du contrôle de style.
hecate: "0.x"
lua: "5.5"
order: 20
source_revision: 2d1454139f302f0187359e251e0eada379cc6e0f
---

# Servir et exporter le contrat

Le [contrat](../reference/glossary.md) d’une application est le document OpenAPI 3.1 que `hecate.openapi` assemble à
partir de sa table de routes. Ce guide est écrit pour hecate 0.x et Lua 5.5, et suppose que vous savez
[acheminer les requêtes](route-requests.md). Chaque route doit avoir un `name` explicite : il devient l’`operationId`.

## Le servir {#serve-it}

Donnez l’option `openapi` à `hecate.kernel.Application`. `info` est obligatoire.

```lua
local kernel = require("hecate.kernel")

local app = kernel.Application({
  routes = { health },
  openapi = { info = { title = "Shop", version = "1.0.0" } },
})
```

Le document est servi par `GET /openapi.json`, par défaut seulement dans l’environnement `development` de la
configuration. Réglez `enabled = true` ou `false` pour changer cela, et `path` ou `name` pour déplacer la route. La
route ne fait pas partie du document, et le document est construit à la première requête, puis conservé.

## L’exporter {#export-it}

`Application:contract(pretty?)` renvoie le texte JSON du document d’une application démarrée, servie ou non. La sortie
est canonique (ordre des membres de la RFC 8785) : deux contrats égaux donnent les mêmes octets, et la différence entre
deux exports est stable.

```lua
app:boot()
local file = assert(io.open("openapi.json", "wb"))
file:write(app:contract(true))
file:close()
```

L’appeler avant `boot`, ou sans l’option `openapi`, lève `hecate.kernel.ModuleError` (`not_booted`, `no_contract`). La
commande `hecate contract export` enveloppera cet appel. Seul le JSON est écrit en 0.1.0.

## Connaître les limites {#know-the-limits}

Un segment générique `{rest...}` du routeur est documenté comme le paramètre de chemin `{rest}` : OpenAPI n’a pas de
segment générique, donc le document ne dit pas que le paramètre couvre plusieurs segments. Un corps de requête est
obligatoire, sauf si la route règle `content_optional = true`.

## Contrôler et comparer {#lint-and-compare}

`openapi.lint(document)` renvoie des constats triés par chemin et par règle : des erreurs (`operation-id-missing`,
`response-description-missing`, `response-undocumented`) et des avertissements (`description-missing`,
`example-missing`, `tag-unused`). `openapi.diff(old, new)` liste les changements entre deux documents et marque ceux
qui rompent la compatibilité. Les deux prennent des documents décodés (`hecate.json.decode`).
