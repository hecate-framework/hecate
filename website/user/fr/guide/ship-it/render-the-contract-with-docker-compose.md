---
description: Lire le contrat OpenAPI de l’étagère à livres comme une page web - exécuter l’application et Swagger UI côte à côte avec Docker Compose, et comprendre pourquoi un navigateur ne laisse le visualiseur lire le contrat que grâce à CORS.
order: 4
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Rendre le contrat avec Docker Compose

*Mon application sert son contrat en JSON. Comment le regarder comme une page que je peux lire et essayer ?*

Le [contrat](../../reference/glossary.md) de l’étagère à livres est un document JSON au format OpenAPI : chaque route,
ses entrées, ses réponses, ses erreurs. Il est fait pour des programmes. Une personne veut une page. Un **visualiseur**
dessine le document comme une page qui liste les routes et vous laisse les appeler. **Swagger UI** en est un très
répandu, et c’est une image de conteneur toute prête.

hecate sert le JSON, `GET /openapi.json`, et aucune page de visualiseur. Un visualiseur est votre propre câblage, et
cette page en montre un avec deux conteneurs, pour le développement. Si les mots image, conteneur et Compose sont
nouveaux, lisez d’abord les deux premières sections de
[Exécuter une application avec Docker Compose](run-with-docker-compose.md). Elles prennent cinq minutes, et cette page
s’appuie sur elles.

```mermaid
flowchart TD
    B["votre navigateur"] -->|"1. la page"| V["visualiseur<br/>localhost:8081"]
    B -->|"2. /openapi.json"| A["étagère à livres<br/>localhost:8080"]
```

Vous ouvrez le visualiseur, et la page du visualiseur va ensuite chercher le contrat auprès de l’application. Deux
serveurs, deux ports. Cette seconde étape est le sujet de la page.

## 1. Exécuter l’ensemble

Les deux conteneurs sont les deux services de `docker/compose/compose.dev.yaml` du dépôt de hecate, montré en entier
dans [Exécuter une application avec Docker Compose](run-with-docker-compose.md#3-development-the-project-mounted-reloaded-on-change).
Copiez le fichier dans votre projet, remplacez `<version>` par une version publiée de hecate, ajoutez
`HECATE_HTTP__HOST: 0.0.0.0` sous `environment` du service `app` (l’étagère à livres doit écouter sur toutes les
interfaces dans un conteneur), et exécutez, depuis la racine du projet :

```sh
docker compose -f compose.dev.yaml up
```

Ouvrez `http://localhost:8081/`. Vous voyez les routes de l’étagère à livres : `GET /books`, `POST /books`,
`GET /books/{id}`, les auteurs, et la sonde de santé. Ouvrez-en une, appuyez sur « Try it out », et le visualiseur
appelle l’application sur `http://localhost:8080/` et montre sa réponse, détails de problème `422` compris. Chaque
schéma de `schemas.lua` y est, avec ses longueurs et son motif : les règles qui refusent un livre sont les règles que
cette page montre.

Le conteneur de l’application est l’image de construction. Elle contient l’exécutable `hecate`, qui embarque Lua 5.5 et
LuaRocks, et une chaîne d’outils C. Votre projet est monté dans `/app`, `hecate install` installe ses dépendances et
`hecate serve --watch` l’exécute : rien n’est construit dans une image. Modifiez un schéma, enregistrez, et rechargez le
visualiseur : le contrat suit.

## 2. Pourquoi le visualiseur a besoin de CORS

Le visualiseur est une page web, et un navigateur impose une règle aux pages web : la **politique de même origine**
(*same-origin policy*). Une page ne peut lire des réponses que de sa propre *origine*, c’est-à-dire le schéma, l’hôte et
le port de son adresse. Le visualiseur vit à `http://localhost:8081` et le contrat à `http://localhost:8080`. Le port
diffère, donc les origines diffèrent, et le navigateur laisserait le visualiseur envoyer la requête mais refuserait de
lui donner la réponse. La règle existe pour qu’une page d’un site malveillant ne puisse pas lire, avec *votre* navigateur
et *votre* session, les réponses de votre banque.

Un serveur peut assouplir la règle pour une page en qui il a confiance. **CORS**, le partage de ressources entre
origines (*cross-origin resource sharing*), est le mécanisme : le navigateur envoie la requête avec un champ d’en-tête
`Origin` qui nomme l’origine de la page, et le serveur répond avec `Access-Control-Allow-Origin` qui nomme l’origine
qu’il accepte. Si elles sont identiques, le navigateur donne la réponse à la page.

```mermaid
sequenceDiagram
    participant V as page du visualiseur
    participant B as navigateur
    participant A as étagère à livres
    V->>B: fetch http://localhost:8080/openapi.json
    B->>A: GET /openapi.json, Origin: http://localhost:8081
    A->>B: 200, Access-Control-Allow-Origin: http://localhost:8081
    Note over B: identique à l’origine de la page : autorisé
    B->>V: le contrat
```

hecate fournit un filtre CORS, désactivé par défaut. Le fichier Compose l’active avec deux variables d’environnement,
qui sont les clés `cors.enabled` et `cors.allowed_origins` de la
[configuration](../../reference/glossary.md#configuration) :

```yaml
      HECATE_CORS__ENABLED: "true"
      HECATE_CORS__ALLOWED_ORIGINS: http://localhost:8081
```

Le script `tour/cors.lua` du projet montre ce que l’application répond avec ces réglages. Lancez-le depuis le
répertoire du projet avec `hecate run tour/cors.lua`.

<!-- example: examples/bookshelf-shipped/tour/cors.lua -->
```lua
-- Why the viewer can read the contract: the CORS fields that the application
-- sends for the origin of the viewer, and only for it. Run it from the
-- project directory: `hecate run tour/cors.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local http = require("hecate.http")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

-- The settings of compose.dev.yaml, as the environment of the application.
local variables = {
  HECATE_SERVER__WORKERS = "1",
  HECATE_HTTP__PORT = "0",
  HECATE_CORS__ENABLED = "true",
  HECATE_CORS__ALLOWED_ORIGINS = "http://localhost:8081",
}
local configuration = config.load({
  properties = serving.properties,
  getenv = function(name) return variables[name] end,
  -- No file of `config/`: the script does not depend on where it runs.
  read_file = function() return nil, "no such file", true end,
})

reactor.run(function()
  local app = bookshelf.application({
    configuration = configuration,
    server = serving.server_options(configuration),
    -- Served in any environment here (by default only in development).
    openapi = { enabled = true, info = { title = "bookshelf", version = "0.1.0" } },
    signals = false,
  })
  local running = reactor.fork(app.serve, app)
  while app:local_address() == nil do reactor.sleep(0.01) end
  local url = "http://127.0.0.1:" .. app:local_address().port .. "/openapi.json"
  local client <close> = http.Client()

  -- A page of another site: the answer carries no permission, so the
  -- browser keeps the script of that page from reading it.
  local other = client:get(url, { fields = { Origin = "https://evil.example" } })
  print(other.status, other.fields:get("Access-Control-Allow-Origin"))
  -- Prints: 200	nil

  -- The page of the viewer: its origin is allowed, and the answer says so.
  local viewer = client:get(url, { fields = { Origin = "http://localhost:8081" } })
  print(viewer.status, viewer.fields:get("Access-Control-Allow-Origin"))
  -- Prints: 200	http://localhost:8081
  print(viewer.fields:get("Vary"))
  -- Prints: Origin

  app:shutdown()
  reactor.join(running)
end)
```

Remarquez que le serveur répond `200` aux deux pages : CORS n’empêche pas le serveur de répondre, il dit au navigateur
ce qu’il faut donner à la page. La page de l’autre site reçoit une réponse sans `Access-Control-Allow-Origin`, donc le
navigateur la retient à cette page. L’origine du visualiseur est nommée, et le navigateur transmet le contrat.
`Vary: Origin` dit aux caches que la réponse dépend de l’`Origin` de la requête.

Limitez la liste des origines au visualiseur, et n’utilisez jamais `*` pour quoi que ce soit qui ne soit pas public :
`*` laisse chaque site lire les réponses de l’application avec les identifiants du navigateur du visiteur. Le filtre
refuse `*` avec des identifiants et avec d’autres origines.

## 3. Rendre le contrat disponible

L’application ne sert le document par défaut que dans l’environnement `development`, et le fichier Compose règle
`HECATE_ENV=development`. Le contrat décrit chaque route de l’application, donc dans un autre environnement la route
est désactivée. Pour le servir quand même, donnez `enabled = true` à l’option `openapi`, et gardez la route inaccessible
depuis l’internet : c’est une carte de votre API pour un attaquant. Les deux ports du fichier Compose ne sont publiés
que sur l’interface de boucle locale, pour la même raison.

> [!NOTE] Pour aller plus loin : servir et exporter le contrat
> [Servir et exporter le contrat](../make-it-serious/serve-and-export-the-contract.md) montre l’option `openapi`,
> comment exporter le document dans un fichier avec `hecate contract export`, et le lint et la comparaison que la CI
> exécute dessus.

## 4. Épingler les images

Chaque image du fichier Compose est épinglée par étiquette, visualiseur compris (`swaggerapi/swagger-ui:v5.18.2`). Pour
un déploiement, épinglez des condensats (`image: name@sha256:...`), et mettez-les à jour volontairement.

## Pour aller plus loin

- [Exécuter une application avec Docker Compose](run-with-docker-compose.md) : le fichier ci-dessus, l’image de
  construction, et la configuration de production qui n’a pas de visualiseur.
- [Servir et exporter le contrat](../make-it-serious/serve-and-export-the-contract.md) : la route, l’export et la
  vérification des changements incompatibles.
- [Filtres](../handle-real-traffic/filters.md) : le filtre CORS parmi les autres, et comment écrire le vôtre.
- [Livrer sur un serveur](deliver-to-a-server.md) : où le contrat n’est pas servi, et comment l’application passe en
  production.
