---
description: Ce qu’est hecate et le besoin auquel il répond - une seule déclaration d’une route et de ses schémas qui donne la validation, les réponses d’erreur et le contrat OpenAPI - ce qu’il contient, ce qu’il n’est pas, à qui il s’adresse et ce qui fonctionne aujourd’hui.
order: 1
source_hash: 36c3e41ceda855de
---

# Qu’est-ce que hecate ?

*Qu’est-ce que ce framework, et à quel besoin répond-il ?*

hecate est un framework pour construire des API web en Lua. Vous déclarez chaque route de votre API une seule fois,
avec la forme de ce qu’elle reçoit et de ce qu’elle répond. hecate vérifie ensuite chaque requête par rapport à cette
déclaration et écrit pour vous le contrat de l’API.

```mermaid
flowchart TD
    D["Vous déclarez<br/>une route + ses schémas"] --> V["Validation de<br/>chaque requête"]
    D --> E["Réponses d’erreur<br/>(détails de problème)"]
    D --> C["Contrat OpenAPI<br/>(un document JSON)"]
    D --> T["Vérifications de vos tests<br/>(prévu)"]
```

La suite de cette page explique le besoin derrière ce schéma, le montre dans un court fichier, et dit honnêtement ce qui
existe aujourd’hui.

## Le besoin : les mêmes faits, écrits à plusieurs endroits

Prenez une petite API qui gère une étagère de livres (*bookshelf*) : des livres, des auteurs, quelques routes. Tôt ou tard, les mêmes faits
sur `POST /books` sont écrits à plusieurs endroits :

- dans le code qui route la requête (`POST /books` va vers cette fonction) ;
- dans le code qui vérifie l’entrée (un titre est un texte non vide, une année est un nombre entier) ;
- dans le code qui construit les réponses d’erreur (ce que voit le client quand le titre manque) ;
- dans la documentation (une page, ou un fichier, qui dit aux clients ce qu’ils doivent envoyer) ;
- dans les tests (qui envoient une requête et regardent la réponse).

Chaque endroit est une copie. Quand une règle change, cinq copies doivent changer. On en oublie une. La documentation
dit que l’année est facultative, le code refuse un livre sans année, et le développeur client le découvre en production.

C’est ce qu’on appelle la dérive : les descriptions de l’API cessent peu à peu de s’accorder avec l’API. C’est la source
de bogues la plus courante à la frontière d’un service, là où entrent des données non fiables.

## L’idée : déclarer une fois, dériver le reste

hecate supprime les copies. Une route et ses [schémas](../../reference/glossary.md#types-and-validation) sont déclarés
une seule fois. Un schéma est la description d’un type de données : « un objet avec un `title`, un texte non vide, et un
`year`, un nombre entier ». Dans hecate, un schéma est une valeur Lua ordinaire : le framework peut donc la lire à
l’exécution.

Tout le reste est dérivé de cette déclaration unique :

- la **validation** du chemin, de la chaîne de requête, des champs d’en-tête et du contenu de chaque requête ;
- la **réponse d’erreur** quand l’entrée est incorrecte, sous la forme d’un document JSON standard ;
- le **contrat**, un document [OpenAPI](https://spec.openapis.org/oas/v3.1.0) 3.1 qui dit à tout client ce que l’API
  accepte et renvoie ;
- la **vérification des réponses** que donne le serveur, en développement et en test, de sorte qu’une réponse qui rompt
  le contrat est attrapée avant qu’un client ne la voie.

La déclaration est l’unique source de vérité. Il n’y a pas de seconde description qui puisse dériver, parce qu’il n’y a
pas de seconde description.

C’est ce que veut dire ici *contract-first* (fondé sur le contrat). Le contrat n’est pas écrit après le code, comme de
la documentation. C’est la déclaration à partir de laquelle le code s’exécute.

## Le voir dans un fichier

Voici une application complète avec une route. Elle reçoit un livre, refuse un livre incorrect, répond avec le livre
qu’elle a stocké, puis relit son propre contrat. Les requêtes sont envoyées dans le même processus : le fichier
s’exécute tel quel.

<!-- example: packages/hecate/examples/hecate.declare_a_route.lua -->
```lua
-- One declaration of a route and its schemas: the framework refuses wrong
-- input, answers with a problem, and writes the OpenAPI contract.
local hecate = require("hecate")
local schema = require("hecate.schema")
local http = require("hecate.http")
local json = require("hecate.json")

local Book = schema.object({
  title = schema.string({ min_length = 1 }),
  year = schema.integer({ minimum = 0 }),
})

local books = hecate.routes("books")
books:post("/books", {
  name = "book.create",
  summary = "Adds a book",
  content = { ["application/json"] = Book },
  responses = { [201] = Book, [422] = hecate.problem.UnprocessableContent },
  action = function(request) return hecate.respond(201, request.content) end,
})

local app = hecate.Application({
  routes = { books },
  openapi = { info = { title = "Bookshelf", version = "1.0.0" } },
})
local serve = app:boot()

-- Asks the application in-process, as a client would over the network.
local function post(content)
  local fields = http.Fields()
  fields:add("content-type", "application/json")
  local response = serve(http.Request({
    method = "POST", target = "/books", fields = fields, content = content,
  }))
  return response.status, json.decode(response.content --[[@as string]])
end

local status, body = post('{"title": "Dune", "year": 1965}')
print(status, body.title, body.year)
-- Prints: 201	Dune	1965

status, body = post('{"title": "", "year": "x"}')
print(status, body.title)
-- Prints: 422	Unprocessable Content
for _, violation in ipairs(body.errors) do
  print(violation.pointer, violation.code)
end
-- Prints: /title	min_length
-- /year	type

-- The contract is derived from the same declaration.
local contract = json.decode(app:contract())
local operation = contract.paths["/books"].post
print(contract.openapi, operation.operationId)
-- Prints: 3.1.0	book.create
print(operation.requestBody.content["application/json"].schema.required[1])
-- Prints: title
```

Lisez d’abord la déclaration, jusqu’à `app:boot()`. `Book` est le schéma. L’appel `books:post` déclare la route : sa
méthode et son chemin, ce que doit être le contenu (`content`), et les réponses qu’elle peut donner (`responses`).
L’`action` est le seul code que vous écrivez pour le comportement, et elle reçoit une requête dont le contenu a déjà
été vérifié.

Lisez ensuite ce qui est affiché. La première requête est correcte et reçoit `201`. La seconde a un titre vide et une
année qui n’est pas un nombre. Sur le réseau, sa réponse est ce document :

```json
{
  "type": "about:blank",
  "title": "Unprocessable Content",
  "status": 422,
  "detail": "The request content does not conform to the contract.",
  "errors": [
    { "code": "min_length", "pointer": "/title", "source": "content" },
    { "code": "type", "pointer": "/year", "source": "content" }
  ]
}
```

Remarquez trois choses. L’action n’a pas été appelée pour la seconde requête : elle a été refusée avant. Les deux
erreurs sont signalées à la fois, chacune avec un `pointer` qui dit où elle se trouve dans le contenu (`/title`,
`/year`) et un `code` qui dit ce qui ne va pas. Et la réponse a une forme fixe et standard qu’un client peut lire sans
connaître votre API.

Vous n’avez écrit ni les vérifications, ni la réponse d’erreur, ni le contrat. Le contrat est un document JSON que
hecate peut servir ou exporter. Pour cette route, il dit que `POST /books` prend un `Book` et répond `201` avec un
`Book`, ou `422` avec un problème :

```mermaid
flowchart TD
    R["Route<br/>POST /books"] --> Q["requestBody<br/>Book"]
    R --> A["201<br/>Book"]
    R --> P["422<br/>détails de problème"]
```

Le schéma simplifie le document. Les dernières lignes du fichier lisent le vrai : sa version, le nom de l’opération et
les propriétés qu’elle exige. Changez `minimum = 0` en `minimum = 1000` et la validation et le contrat changent
ensemble.

> [!NOTE] Ce que ce fichier laisse de côté
> Il ne démarre pas de serveur : c’est le travail de la partie suivante, [Créer votre premier projet](../start/your-first-project.md).

## Ce que contient l’écosystème

hecate est un seul projet fait de nombreux petits paquets conçus pour être utilisés ensemble. Ils partagent une même
façon de déclarer des classes, une même façon de signaler les erreurs, une même façon de configurer et de journaliser,
et un même vocabulaire. Les voici par finalité.

- **Faire beaucoup de choses à la fois.** Un runtime construit sur libuv (la bibliothèque sous Node.js) qui permet à un
  processus de servir des milliers de connexions, pendant que votre code se lit comme du code séquentiel ordinaire.
  Paquets `reactor` et `net`.
- **Parler HTTP.** Un serveur et un client HTTP/1.1, avec des limites qui protègent le serveur, et TLS. Paquet `http`,
  et `net` pour TLS.
- **Router les requêtes.** Les routes sont des données, compilées en un routeur. Paquet `router`.
- **Décrire et vérifier les données.** Schémas, validation, encodage et décodage JSON. Paquets `schema` et `json`.
- **Structurer une application.** Configuration, journalisation, un conteneur qui construit vos services, des filtres
  autour de vos actions, et le noyau qui relie tout cela à la requête. Paquets `config`, `log`, `container` et
  `kernel`.
- **Conserver les données.** Un constructeur de requêtes, des pilotes SQL avec un pool de connexions et des
  transactions, un client Redis, un mappeur objet-relationnel et des migrations. Paquets `query`, `sql`, `postgresql`,
  `mysql`, `sqlite`, `redis`, `orm` et `migration`, que votre projet déclare selon ses besoins (version 0.2.0).
- **Publier le contrat.** Le document OpenAPI 3.1, avec un lint et une comparaison de deux contrats. Paquet `openapi`.
- **Tester et documenter.** Un framework de test avec des cas de test et des fakes, et un générateur qui construit le
  site de documentation d’un projet, celui-ci compris. Paquets `test` et `doc`.
- **Travailler en ligne de commande.** L’exécutable `hecate` crée, lance et teste un projet. Paquet `cli`.

Vous installez une seule chose, `hecate`. Vous ne choisissez pas un routeur, un validateur et un serveur de provenances
différentes pour les coller ensemble.

## Ce qui est vrai aujourd’hui

hecate est jeune. Voici ce qui existe maintenant, et ce qui est seulement prévu.

**Implémenté, en alpha :** le runtime, la couche réseau, JSON, la journalisation, HTTP, le routeur, les schémas, la
configuration, le conteneur, le noyau, le document OpenAPI avec son lint, le framework de test, le générateur de
documentation et l’accès aux données : un constructeur de requêtes, des pilotes SQL pour PostgreSQL, MySQL, MariaDB et
SQLite, un client Redis, un mappeur objet-relationnel et les migrations. L’accès aux données arrive avec la version
0.2.0. L’outil en ligne de commande crée, lance et teste des projets, exporte et lint le contrat, et exécute les
migrations.

**Écrit, pas encore dans une livraison :** `hecate.security`, avec les
[jetons porteurs](../handle-real-traffic/use-bearer-tokens.md), les
[sessions](../handle-real-traffic/use-sessions.md), l’[autorisation](../handle-real-traffic/authorise-requests.md) et le
[hachage des mots de passe](../handle-real-traffic/hash-passwords.md). Il arrive avec une livraison postérieure à la
0.1.0.

**Pas encore implémenté :** les gabarits HTML et WebSocket, et les pilotes MongoDB et SQL Server.

**Prévu :** des tests de contrat générés à partir de la déclaration. Aujourd’hui un test démarre l’application et
vérifie chaque réponse contre les schémas déclarés, et `hecate.test` génère des valeurs d’exemple à partir d’un schéma.

Le guide ne décrit que ce qui fonctionne. Quand une page a besoin de quelque chose qui n’existe pas encore, elle le dit.

## Ce que hecate n’est pas

- **Pas un framework de pages web.** Il répond en JSON. Le rendu HTML est prévu, pas disponible.
- **Pas un portage Lua d’un autre framework.** Il suit son propre vocabulaire, tiré de la littérature : un terme peut
  donc différer de celui que vous connaissez. Le [glossaire](../../reference/glossary.md) donne les correspondances.
- **Pas pour LuaJIT ni pour un Lua ancien.** Il exige Lua 5.5. La prise en charge de Lua 5.4 est prévue.
- **Pas une cible de production sur macOS ou Windows.** Les outils fonctionnent sur les trois systèmes : vous
  développez où vous voulez. La production, c’est Linux.
- **Pas encore HTTP/2 ni HTTP/3.** Le serveur parle HTTP/1.1.

## À qui il s’adresse

hecate s’adresse aux développeurs qui construisent des API JSON et veulent la structure que donnent FastAPI, NestJS,
Symfony ou Spring, en plus léger, en Lua. Il convient à une équipe qui tient à un contrat auquel ses clients peuvent se
fier, et à un service qui doit rester petit et rapide.

Il demande que vous lisiez du Lua. Vous n’avez pas besoin de connaître les coroutines ni libuv : le guide explique
chaque idée quand vous la rencontrez.

## Aller plus loin

- [Concepts clés](key-concepts.md) : la poignée d’idées sur lesquelles repose le reste de hecate, un schéma chacune.
- [La vie d’une requête](life-of-a-request.md) : ce que fait le framework entre l’arrivée d’une connexion et le départ
  d’une réponse.
- [Schémas et contrats](schemas-and-contracts.md) : pourquoi un schéma est une valeur d’exécution et ce que cela permet.
- [Créer votre premier projet](../start/your-first-project.md) : une API d’étagère de livres qui tourne sur votre machine,
  fichier par fichier.
