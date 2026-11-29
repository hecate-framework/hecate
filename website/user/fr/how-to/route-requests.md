---
description: Déclarer des routes comme des données, les compiler avec hecate.router, apparier des requêtes avec des segments statiques, paramétrés et génériques, répondre 404 et 405 avec Allow, et construire des URL à partir des noms de routes.
hecate: "0.x"
lua: "5.5"
order: 13
source_revision: 76389cebbaa19104cfd5ef494ef13ec4ba2138b8
---

# Acheminer les requêtes

Ce guide montre comment déclarer des routes, apparier des requêtes avec elles et construire des URL à partir des noms
de routes avec `hecate.router`. Il est écrit pour hecate 0.x et Lua 5.5.

`hecate.router` répond à une seule question : quelle route sert cette méthode et ce chemin ? Il transforme une table de
routes en arbre radix compilé, une seule fois. Il n’appelle pas l’[action](../reference/glossary.md#object-model-and-architecture)
(la fonction qui sert une requête), ne valide pas les paramètres et ne construit pas de réponses. Le noyau le fait à
partir de la réponse du routeur.

Le routeur ne dépend que de `hecate.core`. Il n’a besoin d’aucun module natif.

## Déclarer et apparier

Une route est une table avec ces clés :

- `method`, une méthode ou une liste de méthodes ;
- `path`, un [gabarit de chemin](../reference/glossary.md#http) (*path template*) : un chemin dont les segments peuvent
  être des paramètres, comme `/users/{id}` ;
- un `name` facultatif ;
- toutes les métadonnées que vous voulez récupérer.

Le routeur conserve la table que vous lui donnez. La liste des routes est la
[table de routes](../reference/glossary.md#http) (*route table*).

<!-- example: packages/router/examples/hecate.router.Router.lua -->
```lua
-- Declare routes as data, compile them once, match requests and build URLs
-- from route names.
local router = require("hecate.router")

local routes = router.Router({
  { method = "GET", path = "/users", name = "users.list" },
  { method = "GET", path = "/users/{id}", name = "users.show" },
  { method = "DELETE", path = "/users/{id}", name = "users.delete" },
  { method = "GET", path = "/users/me", name = "users.me" },
  { method = "GET", path = "/static/{path...}", name = "static" },
})

-- A match carries the route and its parameters, or the status to answer.
local function show(method, path)
  local match = routes:match(method, path)
  if match.status == 200 then
    return method, path, match.route.name, match.parameters.id or match.parameters.path or "-"
  end
  return method, path, match.status, match.allow_field or "-"
end

print(show("GET", "/users/42"))
-- Prints: GET	/users/42	users.show	42
print(show("GET", "/users/me"))
-- Prints: GET	/users/me	users.me	-
print(show("DELETE", "/users/me"))
-- Prints: DELETE	/users/me	users.delete	me
print(show("POST", "/users/42"))
-- Prints: POST	/users/42	405	DELETE, GET, HEAD, OPTIONS
print(show("GET", "/static/css/site.css"))
-- Prints: GET	/static/css/site.css	static	css/site.css
print(show("GET", "/nothing"))
-- Prints: GET	/nothing	404	-
print(routes:url_for("users.show", { id = "Ada Lovelace" }))
-- Prints: /users/Ada%20Lovelace
```

`match` renvoie toujours un `Match`. Son `status` dit quoi faire :

| Statut | Signification | Autres champs |
|---|---|---|
| 200 | une route sert la requête | `route`, `parameters` |
| 204 | `OPTIONS` automatique | `allow`, `allow_field` |
| 400 | le chemin est illisible | `reason` |
| 404 | aucune route n’a ce chemin | aucun |
| 405 | le chemin existe, mais pas pour cette méthode | `allow`, `allow_field` (le champ `Allow`, RFC 9110 section 10.2.1) |


## Gabarits de chemin

Les gabarits sont un sous-ensemble du niveau 1 de la RFC 6570. Un segment est de l’un de ces trois types :

- **Littéral.** `/users` est un chemin littéral. Les segments littéraux distinguent les majuscules des minuscules et
  peuvent contenir des octets encodés en pourcentage.
- **Paramètre.** `{id}` lie un segment non vide. Du texte littéral peut entourer l’expression dans un segment :
  `/files/{name}.json` lie `name` à `data` pour `/files/data.json`, et `v{major}` lie `major` à `2` pour `/v2`. Un
  segment ne contient qu’une expression : `{a}-{b}` est refusé.
- **Générique.** `{path...}`, en dernier segment, lie le reste du chemin (au moins un segment) sous la forme d’une
  seule chaîne. Les `/` de cette chaîne séparent les segments. La notation `...` est propre au routeur : elle ne vient
  pas de la RFC 6570.

### Précédence

Quand plusieurs routes pourraient servir un chemin, le routeur préfère, segment par segment :

1. un segment statique ;
2. un paramètre entouré de texte littéral, le texte le plus long d’abord ;
3. un paramètre simple ;
4. un segment générique.

Quand la branche préférée n’a pas de route pour la méthode, le routeur revient vers une branche de moindre précédence.

Deux paramètres entourés de texte littéral de même longueur, qui peuvent correspondre à un même segment, n’ont aucune
précédence l’un sur l’autre. `/f/a{x}` et `/f/{y}b` correspondent toutes deux à `/f/a1b` : deux telles routes pour une
même méthode sont donc refusées au démarrage (`ambiguous_route`). `/f/a{x}` et `/f/b{x}` ne correspondent jamais au
même segment et sont acceptées.

### Coût

Un segment statique coûte un accès de table, quel que soit le nombre de routes. Les paramètres entourés de texte
littéral à une même position sont essayés un par un : leur coût croît avec leur nombre à cet endroit. Un retour vers une
autre branche visite au plus la partie de l’arbre que le chemin atteint.

## Le chemin de la requête

`http.Request.path` est brut. Le routeur décode chaque segment séparément et résout les
[segments point](../reference/glossary.md#http) (*dot segments*, `.` et `..`) avant d’apparier (RFC 3986 sections 2.1
et 5.2.4) :

<!-- example: packages/router/examples/hecate.router.path.lua -->
```lua
-- The router reads the raw path of a request: each segment is decoded on its
-- own and dot segments are resolved first.
local router = require("hecate.router")

local routes = router.Router({
  { method = "GET", path = "/files/{name}", name = "file" },
  { method = "GET", path = "/docs/{topic}/index", name = "index" },
})

-- An encoded slash is data: it does not split the segment.
print(routes:match("GET", "/files/reports%2F2026.pdf").parameters.name)
-- Prints: reports/2026.pdf

-- Dot segments never climb above the root and are resolved before matching.
print(routes:match("GET", "/docs/x/../y/./index").parameters.topic)
-- Prints: y
print(routes:match("GET", "/../../files/a").parameters.name)
-- Prints: a

-- A path that cannot be read is a 400, not a 404.
local bad = routes:match("GET", "/files/%zz")
print(bad.status, bad.reason)
-- Prints: 400	malformed_percent_encoding
```

- `%2F` reste à l’intérieur de son segment. Un segment générique refuse un segment dont le texte décodé contient un
  `/`, de sorte que `..%2F..%2Fsecret` n’atteint jamais une action sous la forme `../../secret`.
- `%2E` est un point, comme le dit la RFC 3986 section 6.2.2.2. Un `.` ou `..` décodé est un segment point ;
  `%252e` est le texte `%2e`.
- Les segments vides sont conservés : `/a//b` ne correspond pas à `/a/{x}/b`.
- Une séquence de pourcentage mal formée et un octet NUL encodé donnent le statut 400. Un chemin qui ne commence pas
  par `/` aussi (`reason` vaut `not_absolute`).

## Différences avec les normes et avec les attentes courantes

Le routeur suit la RFC 6570 (gabarits), la RFC 3986 (chemins) et la RFC 9110 (méthodes, `Allow`). Là où il ne les suit
pas, l’écart est listé ici avec sa raison. Seules des raisons de sécurité et de performance majeure justifient un
écart.

| Écart | Ce que fait le routeur | Raison |
|---|---|---|
| Niveaux 2 à 4 de la RFC 6570 | Seulement les expressions de niveau 1 : pas de `{+path}`, `{/path*}`, `{?query}`, pas de modificateurs. | L’appariement d’une requête avec un gabarit n’est pas défini par la RFC 6570, et la requête (*query*) ne fait pas partie de la route (`schema` la valide). Le niveau 1 est ce qu’un arbre radix peut apparier sans ambiguïté. |
| Plusieurs expressions dans un segment | `{a}-{b}` est refusé au démarrage (`invalid_template`, avec `template_reason` valant `mixed_segment`). | Le partage de `x-y-z` entre `a` et `b` est ambigu, et un apparieur qui les essaie tous coûte plus d’un accès de table par segment (performance). |
| Segment générique | `{path...}` est la notation propre au routeur, en dernier segment seulement, un ou plusieurs segments non vides. Avec `trailing_slash = "strict"`, il ne correspond pas à un chemin qui se termine par une barre oblique : `/static/a/` finit par un segment vide, que `/static/{path...}` refuse (404 ou 405). | La RFC 6570 n’a pas de notation pour apparier plusieurs segments. La notation n’est pas une expression de la RFC 6570. Un segment vide est refusé pour la raison de la ligne « Valeur vide ». |
| Valeur vide | `{id}` ne correspond jamais à un segment vide : `/a//b` ne correspond pas à `/a/{x}/b`, et `/files/.json` lie `name` à rien, donc ne correspond pas à `/files/{name}.json`. | La RFC 6570 permet une expansion vide. Un identifiant vide n’est pas une valeur qu’un utilisateur attend qu’une route lie, et un segment vide est une façon classique de tromper les vérifications de chemin (sécurité). |
| Barre oblique encodée dans un segment générique | Un segment générique refuse un segment dont le texte décodé contient `/` (404 ou 405). Un `{id}` l’accepte. | La RFC 3986 dit que `%2F` est une donnée. L’accepter dans un segment générique laisse `..%2F..%2Fsecret` ressembler à un chemin auquel une action de fichiers fait ensuite confiance (sécurité, un durcissement que d’autres frameworks appliquent aussi à leurs segments génériques). |
| Chemin illisible | Une séquence de pourcentage mal formée ou `%00` donne le statut 400, pas 404. | La RFC 3986 section 2.1 le rend mal formé. NUL tronque les chaînes dans le code C et les systèmes de fichiers (sécurité). |
| Valeurs de `url_for` | Elle refuse une valeur vide, un octet NUL et une valeur qui forme le segment point `.` ou `..`. | L’appariement ne les relirait jamais, et un segment point est résolu par les clients et par ce routeur (sécurité). L’expansion de la RFC 6570 les accepte. |
| UTF-8 invalide | Une valeur décodée est une suite d’octets, non vérifiée. | La RFC 3986 encode des octets en pourcentage et n’impose aucun codage. La validation revient à `schema`. |
| Barre oblique finale | Par défaut, `/a` et `/a/` sont le même chemin (`trailing_slash = "ignore"`). La RFC 3986 les traite comme des URI différentes ; `trailing_slash = "strict"` la suit. | Ce n’est pas une raison de sécurité ni de performance : c’est le comportement qu’on attend d’un routeur, et le choix de défaut du propriétaire. La politique stricte reste à une option près. |
| Redirection | Le routeur ne redirige jamais, par exemple de `/a/` vers `/a`. | Un chemin, une réponse, sans seconde requête. Une politique de redirection est celle de l’application (`kernel`), pas celle du routeur. |

## Barre oblique finale, HEAD et OPTIONS

Par défaut, `/users` et `/users/` sont le même chemin (`trailing_slash = "ignore"`), quelle que soit la forme déclarée
par la route. Deux routes qui ne diffèrent que par la barre oblique sont donc ambiguës. `url_for` garde la forme
déclarée par la route.

Avec `trailing_slash = "strict"`, `/users` et `/users/` sont deux chemins différents, comme dans la RFC 3986. Dans les
deux modes, le routeur ne redirige jamais.

Le routeur répond de lui-même pour deux méthodes :

- `HEAD` est servi par la route `GET`, sauf si vous déclarez une route `HEAD`. `automatic_head = false` désactive ce
  comportement.
- `OPTIONS` répond par le statut 204 avec `Allow`, sauf si vous déclarez une route `OPTIONS`.
  `automatic_options = false` le désactive, et la réponse est alors 405.

Le `Allow` d’un 405 énumère aussi ces méthodes automatiques.

## Erreurs détectées au démarrage

`router.Router(routes, options)` compile les routes une seule fois, et le résultat ne change plus jamais. `routes` est
une liste dont les clés sont exactement 1..n : une table associative, ou une liste avec un trou, lève une
`ArgumentError`.

Une table de routes que le routeur refuse lève `router.RouteTableError`, une `ConfigurationError`. Son contexte
contient :

- un `context.reason` stable ;
- la position de la route, `context.index` ;
- pour les conflits, l’autre route, `context.other_index`.

| Raison | Cause |
|---|---|
| `invalid_route` | pas une table, ni `method` ni `path`, un `name` incorrect |
| `invalid_method` | pas un jeton, une liste vide, une méthode répétée |
| `invalid_template` | un gabarit que la grammaire refuse (`context.template_reason` dit pourquoi) |
| `duplicate_name` | deux routes avec le même nom |
| `ambiguous_route` | deux routes qui servent la même méthode pour les mêmes chemins sans précédence entre elles, par exemple `/users/{id}` et `/users/{user}`, ou `/f/a{x}` et `/f/{y}b` |

`/users/me` et `/users/{id}` ne sont pas ambiguës : la route statique a la précédence.

## Routage inverse et introspection

`routes:url_for(name, parameters)` construit le chemin d’une route nommée. Les valeurs sont des chaînes ou des entiers
et sont encodées en pourcentage, y compris pour un segment générique. La chaîne d’un segment générique conserve ses `/`.

`url_for` lève une `ArgumentError` pour :

- un nom inconnu ;
- un paramètre manquant ou inconnu ;
- une valeur qu’aucun chemin de requête ne pourrait porter : vide, un octet NUL, ou une valeur qui fait du segment `.`
  ou `..`.

Pour la génération OpenAPI et la documentation, le routeur rend ses routes. `routes:routes()` énumère les routes
déclarées dans l’ordre, et `routes:route(name)` en trouve une par son nom.

## Voir aussi

- [Servir du HTTP](serve-http.md)
- [Filtres](filters.md)
- [Le modèle HTTP](../explanation/http-model.md)
- Référence : [`hecate.router`](../reference/router/index.md)
