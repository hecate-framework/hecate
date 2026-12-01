---
description: Exécuter une application hecate avec Docker Compose, en développement (image de construction, rechargement, visionneuse du contrat) et en production (image d’exécution, lecture seule, sans compilateur).
hecate: "0.x"
lua: "5.5"
order: 24
source_revision: f62de47628a7cbc826cbe20a83b080a97487b6ac
---

# Exécuter une application avec Docker Compose

Ce guide est écrit pour hecate 0.x et Lua 5.5. Il donne un fichier Compose pour le développement et un pour la
production, chacun sur l’image qui lui convient. Les images sont publiées avec une version de Hecate : remplacez
`<version>` par l’une d’elles.

| Environnement | Image | À quoi elle sert |
|---|---|---|
| Développement | `hecate/build` | l’exécutable `hecate` et une chaîne d’outils C : elle installe les dépendances du projet, en compilant celles qui le demandent, et recharge à chaque modification |
| Production | une image à vous, `FROM hecate/runtime` | l’exécutable `hecate` et les certificats d’autorité seulement : pas de compilateur, pas d’arborescence source à modifier |

Les deux existent en variantes `debian` (par défaut) et `alpine`. Dans un conteneur, l’application doit écouter sur
`0.0.0.0`, et non sur `127.0.0.1` : réglez en conséquence le `host` des options de serveur de votre `Application`.

## Développement {#development}

Il y a deux façons de faire entrer les dépendances dans le conteneur de développement. Choisissez selon la taille du
projet :

| | Installer à chaque démarrage | Installer dans une couche d’image |
|---|---|---|
| Comment | le conteneur exécute `hecate install` avant de servir | l’image est construite avec les dépendances, et seul votre source est monté |
| Fichiers | `compose.dev.yaml` du dépôt | un `Dockerfile.dev` et un service Compose qui le construit |
| Démarrage | plus lent : l’installation s’exécute à chaque fois, et une arborescence neuve compile les rocks qui le demandent | immédiat, une fois l’image construite |
| Après un changement des dépendances | redémarrez le conteneur, ou relancez `hecate install` dans celui qui tourne (`docker compose exec app hecate install`) | Compose reconstruit l’image (`develop.watch`, Compose 2.22 ou ultérieur) |
| Pièces mobiles | peu : une image, une commande | plus : un Dockerfile, une construction, une règle de surveillance |
| Convient à | petits projets, peu ou pas de rocks à compiler, un premier essai | projets plus grands, nombreuses dépendances, un rock qui compile, une équipe où le temps de démarrage compte |

Commencez par la première, et passez à la seconde quand l’installation au démarrage devient une gêne.

### Installer à chaque démarrage {#install-at-each-start}

Le fichier est `docker/compose/compose.dev.yaml` du dépôt. Copiez-le dans votre projet, remplacez `<version>`, et
exécutez depuis la racine du projet :

```sh
docker compose -f compose.dev.yaml up
```

Le projet est monté, `hecate install` récupère ses dépendances et `hecate serve --watch` redémarre à chaque
modification. Les rocks sont conservés dans un volume nommé, car ils sont construits pour Linux. L’application répond
sur `http://localhost:8080/` et Swagger UI sur `http://localhost:8081/`, avec le
[contrat rendu](render-the-contract-with-docker-compose.md). Les deux ports sont publiés sur l’interface de
rebouclage seulement.

### Installer dans une couche d’image {#install-in-an-image-layer}

Installez plutôt les dépendances à la construction de l’image. Le cache de couches de Docker ne répète alors
l’installation que lorsque le fichier de verrouillage change. Ajoutez un `Dockerfile.dev` à côté du fichier Compose :

```dockerfile
FROM hecate/build:<version>-lua5.5-debian
WORKDIR /app
# The manifest and the lockfile alone: this layer is rebuilt only when they change.
COPY --chown=hecate hecate.project.lua hecate.lock ./
RUN hecate install --frozen
```

et laissez le service `app` le construire (en remplaçant `image` et la commande de `compose.dev.yaml` ; gardez son
service `viewer`, son environnement et ses ports), montez le source par-dessus et demandez à Compose de le
reconstruire quand le fichier de verrouillage change (`develop.watch` demande Docker Compose 2.22 ou ultérieur) :

```yaml
services:
  app:
    build:
      context: .
      dockerfile: Dockerfile.dev
    working_dir: /app
    volumes:
      - ./src:/app/src
      - ./config:/app/config
      - ./main.lua:/app/main.lua
    command: ["hecate", "serve", "--watch"]
    develop:
      watch:
        - action: rebuild
          path: hecate.lock
```

Lancez-le avec `docker compose -f compose.dev.yaml up --watch`. L’arborescence installée reste dans l’image, et seul
votre source est monté : rien de construit pour Linux n’est écrit dans le dossier du projet. Après un changement des
dépendances, `hecate.lock` change, et Compose reconstruit l’image et redémarre l’application.

## Production {#production}

Construisez l’image de l’application en deux étapes, pour que l’image finale n’ait pas de compilateur :

```dockerfile
FROM hecate/build:<version>-lua5.5-debian AS build
WORKDIR /app
COPY --chown=hecate . .
RUN hecate install --frozen

FROM hecate/runtime:<version>-lua5.5-debian
COPY --from=build --chown=hecate /app /app
ENV HECATE_ENV=production
CMD ["hecate", "serve"]
```

`--frozen` installe exactement ce que consigne `hecate.lock`. Gardez `.git`, les tests et les fichiers locaux hors de
l’image avec un `.dockerignore`. Poussez l’image vers votre registre, puis utilisez `docker/compose/compose.prod.yaml` :

```sh
docker compose -f compose.prod.yaml up -d
```

Le fichier exécute l’image avec l’utilisateur non privilégié de l’image d’exécution, un système de fichiers racine en
lecture seule, aucune capacité Linux et `no-new-privileges`. Les réglages du déploiement et les secrets sont dans
`app.env`, à côté du fichier Compose et hors du contrôle de version (variables `HECATE_*` ; un secret peut être un
fichier, `HECATE_<KEY>_FILE`). Il n’y a pas de visionneuse : le contrat n’est servi que lorsque l’application tourne
en `development` ou lorsque vous réglez `openapi.enabled`. TLS et le port public relèvent du proxy inverse ou de
l’équilibreur de charge de votre plateforme ; le port est publié sur l’interface de rebouclage pour lui.
`docker compose stop` envoie `SIGTERM`, et l’application termine les requêtes en cours avant de sortir (voir
[Déploiement multi-processus](multi-process-deployment.md)).

## Épingler les images {#pin-the-images}

Chaque image est épinglée par son étiquette. Épinglez des empreintes (`image: name@sha256:...`) pour un déploiement, et
mettez-les à jour délibérément.
