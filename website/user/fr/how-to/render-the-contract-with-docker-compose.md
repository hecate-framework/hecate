---
description: Rendre le contrat OpenAPI d’une application dans Swagger UI avec Docker Compose - l’application dans l’image d’exécution publiée et une image de visionneuse épinglée.
hecate: "0.x"
lua: "5.5"
order: 25
source_revision: f62de47628a7cbc826cbe20a83b080a97487b6ac
---

# Rendre le contrat avec Docker Compose

L’application ne sert que le contrat JSON, `GET /openapi.json` (voir [Servir et exporter le contrat](serve-and-export-the-contract.md)).
Elle n’a pas de page de visionneuse : une visionneuse est votre propre câblage. Ce guide est écrit pour hecate 0.x et
Lua 5.5 et montre un câblage à deux conteneurs. Il demande une version publiée de Hecate : les images sont publiées
avec la version.

## Lancer la pile {#run-the-stack}

Le fichier est `docker/compose/compose.dev.yaml` du dépôt, décrit dans [Exécuter une application avec Docker Compose](run-with-docker-compose.md).
Copiez-le dans votre projet, remplacez `<version>` par une version publiée de Hecate, et exécutez, depuis la racine du
projet :

```sh
docker compose -f compose.dev.yaml up
```

Ouvrez `http://localhost:8081/` pour la visionneuse. L’application répond sur `http://localhost:8080/`.

Le conteneur de l’application est l’image de construction publiée, qui contient l’exécutable `hecate` (il embarque
Lua 5.5 et LuaRocks) et une chaîne d’outils C. Votre projet est monté dans `/app`, `hecate install` installe ses
dépendances et `hecate serve --watch` l’exécute : rien n’est construit dans une image. Dans un conteneur,
l’application doit écouter sur `0.0.0.0`, et non sur `127.0.0.1` : réglez en conséquence le `host` des options de
serveur de votre `Application`. Pour livrer l’application sous forme d’image au lieu de la monter, construisez-la en
deux étapes : `FROM hecate/build`, copiez le projet et exécutez `hecate install` (certains rocks compilent), puis
`FROM hecate/runtime` et copiez le projet avec son arborescence.

## Pourquoi CORS {#why-cors}

Un navigateur applique la politique de même origine. La visionneuse et l’application ont des origines différentes
(deux ports) : la visionneuse ne peut lire `/openapi.json` que si l’application envoie les champs de réponse CORS pour
l’origine de la visionneuse. Le fichier Compose active le filtre CORS fourni par l’environnement
(`HECATE_CORS__ENABLED` et `HECATE_CORS__ALLOWED_ORIGINS`, les clés `cors.enabled` et `cors.allowed_origins`). Limitez
la liste des origines à la visionneuse : n’utilisez pas `*`.

## Rendre le contrat disponible {#make-the-contract-available}

Le document n’est servi par défaut que dans l’environnement `development`. Le fichier Compose règle
`HECATE_ENV=development`. Pour le servir dans un autre environnement, donnez plutôt `enabled = true` à l’option
`openapi`, et gardez la route inaccessible depuis internet : elle décrit chaque route de l’application. Les deux ports
sont publiés sur l’interface de rebouclage seulement.

## Épingler les images {#pin-the-images}

Chaque image du fichier Compose est épinglée par son étiquette. Épinglez des empreintes (`image: name@sha256:...`)
pour un déploiement, et mettez-les à jour délibérément.
