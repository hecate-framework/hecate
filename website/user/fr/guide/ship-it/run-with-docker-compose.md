---
description: Exécuter l’étagère à livres dans des conteneurs avec Docker Compose - ce que sont une image, un conteneur et Compose, les deux images de hecate, un environnement de développement qui recharge à chaque modification, et un environnement de production verrouillé construit en deux étapes.
order: 3
source_hash: 6c0991610a488d7a
---

# Exécuter une application avec Docker Compose

*Je veux exécuter mon application dans un conteneur, sur ma machine pendant que je développe et sur un serveur en
production. Qu’écrire ?*

Un conteneur exécute les mêmes fichiers avec les mêmes dépendances où qu’il démarre, c’est pourquoi les équipes y
livrent leurs applications. Cette page explique les quelques idées dont vous avez besoin, puis donne deux
configurations pour l’étagère à livres : une pour le développement, une pour la production. Le code est le projet
`examples/bookshelf-shipped`. Un démon Docker et la commande `docker compose` sont les seuls outils nécessaires. Vous
n’avez pas besoin de Lua sur l’hôte.

> [!NOTE] Les images viennent avec une version
> Les images de hecate sont publiées avec une version de hecate. Dans les fichiers ci-dessous, remplacez `<version>`
> par une version publiée, par exemple `0.1.0`.

## 1. Quatre mots : image, conteneur, Compose, registre

Une **image** est un système de fichiers figé plus une commande par défaut : l’exécutable `hecate`, vos fichiers, et ce
dont ils ont besoin. Elle ne change jamais une fois construite. Un **conteneur** est une copie d’une image en cours
d’exécution, isolée du reste de la machine : il voit ses propres fichiers, ses propres processus et son propre réseau.
**Docker** construit des images et exécute des conteneurs. Un **registre** est un serveur qui stocke des images, pour
qu’un serveur puisse tirer celle que vous avez construite.

**Docker Compose** décrit plusieurs conteneurs dans un fichier et les démarre avec une seule commande. Chaque entrée est
un *service* : l’image à utiliser, les fichiers à monter depuis votre machine, les variables d’environnement, les ports
à ouvrir. En développement, l’étagère à livres a deux services : votre application, et un visualiseur de son contrat. En
production, elle en a un.

## 2. Les deux images de hecate

hecate publie deux images, et chacune fait un seul travail.

- **`hecateframework/build`** contient l’exécutable `hecate` et une chaîne d’outils C (compilateurs, CMake, git). Elle construit.
  Certaines dépendances d’un projet contiennent du code C, et `hecate install` les compile ici.
- **`hecateframework/runtime`** contient l’exécutable `hecate` et les certificats de CA du système (le magasin de confiance dont
  les clients TLS ont besoin), et s’exécute sous un utilisateur sans privilèges. Elle n’a pas de compilateur, donc elle
  est petite, et un attaquant qui y entre ne trouve aucun outil. Elle exécute.

Les deux existent en deux variantes : `debian` (la valeur par défaut) et `alpine`, un Linux plus petit. L’étiquette dit
laquelle : `<version>-lua5.5-debian`, par exemple `0.1.0-lua5.5-debian`. Vous trouvez aussi `<major.minor>` et
`latest`, qui est la Debian. Les deux existent pour `linux/amd64` et `linux/arm64`.

Une troisième image, **`hecateframework/dev`**, sert aux conteneurs de développement (un `devcontainer.json`, par exemple) :
l’image de construction plus le serveur de langage (LuaLS) et des outils de débogage (gdb, strace, jq). Elle n’existe que
en variante `debian`, et elle n’a pas de formateur de code, car aucun ne gère encore Lua 5.5. Ne la livrez pas.

Les deux travaillent ensemble dans une **construction en plusieurs étapes** (*multi-stage build*) : un Dockerfile part de
l’image de construction, installe les dépendances, puis repart de l’image d’exécution et y copie le résultat. Seule la
dernière étape devient l’image que vous livrez.

```mermaid
flowchart TD
    B["hecateframework/build<br/>exécutable + compilateur"] -->|"hecate install --frozen"| T["votre projet<br/>+ lua_modules"]
    T -->|"copié dans"| R["hecateframework/runtime<br/>exécutable seul"]
    R --> I["votre image<br/>registry.example.com/bookshelf"]
    I --> C["conteneur"]
```

Une chose de plus est vraie de tout conteneur. À l’intérieur, `127.0.0.1` est le conteneur lui-même, et le port que
Docker publie atteint le conteneur de l’extérieur, sur son autre interface. Une application qui écoute sur `127.0.0.1`
dans un conteneur ne peut pas être atteinte. Elle doit écouter sur `0.0.0.0`, toutes les interfaces. Dans l’étagère à
livres, c’est la clé `http.host`, que vous réglez avec la variable `HECATE_HTTP__HOST=0.0.0.0`. Les fichiers ci-dessous
le font.

## 3. Développement : le projet monté, rechargé à chaque modification {#3-development-the-project-mounted-reloaded-on-change}

En développement, vous ne voulez pas reconstruire une image à chaque modification. À la place, le conteneur exécute
l’image de construction, votre projet y est *monté* (le conteneur voit votre dossier, pas une copie), et
`hecate serve --watch` redémarre l’application quand un fichier source change. Le même fichier démarre aussi Swagger UI,
un visualiseur qui dessine le contrat de l’API comme une page web. C’est le `docker/compose/compose.dev.yaml` du dépôt
de hecate. Copiez-le dans votre projet (ou lancez `hecate generate compose`, qui l’écrit avec votre version de Hecate déjà renseignée) et remplacez `<version>` :

<!-- example: docker/compose/compose.dev.yaml -->
```yaml
# Development: the application in the build image (it has the C toolchain, so `hecate install` can compile rocks), the
# project mounted and reloaded on change, and Swagger UI reading /openapi.json. The viewer and the application have
# different origins, so the application sends CORS response fields for the viewer (the `cors.*` keys, set below through
# the environment). Every image is pinned by tag; replace <version> with a published Hecate version (for example 0.1.0).
# Guide: website/user/en/guide/ship-it/run-with-docker-compose.md
#
#   docker compose -f compose.dev.yaml up
#   http://localhost:8081/   the viewer
#   http://localhost:8080/   the application
services:
  app:
    image: hecateframework/build:<version>-lua5.5-debian
    working_dir: /app
    volumes:
      - .:/app
      # The rocks are built for Linux: keep them out of the project folder when the host is macOS or Windows.
      - deps:/app/lua_modules
    command: ["sh", "-c", "hecate install && hecate serve --watch"]
    # The application must listen on 0.0.0.0 inside the container (the `host` of its server options). On a Linux host,
    # run as your user so that the files written to the mounted project are yours: `user: "1000:1000"`.
    environment:
      HECATE_ENV: development
      HECATE_CORS__ENABLED: "true"
      HECATE_CORS__ALLOWED_ORIGINS: http://localhost:8081
    ports:
      # Loopback only: /openapi.json is served because the application runs in development; do not publish it.
      - "127.0.0.1:8080:8080"
    stop_grace_period: 15s

  viewer:
    image: swaggerapi/swagger-ui:v5.18.2
    environment:
      URL: http://localhost:8080/openapi.json
    ports:
      - "127.0.0.1:8081:8080"
    depends_on:
      - app

volumes:
  deps:
```

Ajoutez une ligne sous `environment` du service `app`, comme le dit le commentaire : l’application en a besoin pour
être joignable :

```yaml
      HECATE_HTTP__HOST: 0.0.0.0
```

Puis, depuis la racine du projet :

```sh
docker compose -f compose.dev.yaml up
```

Lisez ce que fait le fichier. Le service `app` exécute `hecate install` (il télécharge les dépendances dans
`lua_modules`, qui vit dans un volume nommé, `deps`, parce que les rocks sont construits pour Linux et ne doivent pas
atterrir dans votre dossier macOS ou Windows), puis `hecate serve --watch`. `HECATE_ENV=development` sélectionne
`config/development.lua`, qui règle un seul worker, et active la route du contrat. L’application répond sur
`http://localhost:8080/` et le visualiseur sur `http://localhost:8081/`. Les deux ports sont publiés sur l’interface de
boucle locale seulement : aucune autre machine ne peut atteindre votre serveur de développement. Les lignes CORS
permettent au visualiseur de lire le contrat, et la page
[Rendre le contrat avec Docker Compose](render-the-contract-with-docker-compose.md) explique pourquoi elles sont
nécessaires. `docker compose down` arrête tout.

### Installer les dépendances dans une couche, pour un projet plus gros

Le fichier ci-dessus installe les dépendances à chaque démarrage. C’est simple : une image, une commande. C’est aussi
lent quand il y a beaucoup de dépendances ou une qui se compile, parce que l’installation se refait à chaque fois.
L’alternative est d’installer dans l’image, une fois. Docker garde chaque étape d’un Dockerfile comme une *couche* et
réutilise une couche quand ses entrées n’ont pas changé, donc l’installation n’est refaite que quand le fichier de
verrou change. Voici le `Dockerfile.dev` du projet :

<!-- example: examples/bookshelf-shipped/Dockerfile.dev -->
```dockerfile
# The development image: the dependencies are installed in a layer, and the
# source is mounted over it by compose.dev-layers.yaml. The base image is
# Hecate 0.1.0, pinned by the digest of its manifest list: for another version,
# change the tag and the digest (`docker buildx imagetools inspect <image>`).
FROM hecateframework/build:0.1.0-lua5.5-debian@sha256:29206258665202792ba9824dc4e8853b1847dff64800971049abec7e9260c56b
WORKDIR /app
# The manifest and the lockfile alone: this layer is rebuilt only when they
# change.
COPY --chown=hecate hecate.project.lua hecate.lock ./
RUN hecate install --frozen
```

Et voici le fichier Compose qui le construit et ne monte que la source par-dessus le résultat :

<!-- example: examples/bookshelf-shipped/compose.dev-layers.yaml -->
```yaml
# Development with the dependencies in an image layer: `docker compose -f
# compose.dev-layers.yaml up --watch` (Docker Compose 2.22 or later). It is
# compose.dev.yaml of the Hecate repository, with the `app` service built from
# Dockerfile.dev instead of installing at each start.
services:
  app:
    build:
      context: .
      dockerfile: Dockerfile.dev
    working_dir: /app
    volumes:
      # Only the source is mounted: the installed tree stays in the image.
      - ./src:/app/src
      - ./config:/app/config
      - ./main.lua:/app/main.lua
    command: ["hecate", "serve", "--watch"]
    environment:
      HECATE_ENV: development
      # Inside the container the application listens on every interface.
      HECATE_HTTP__HOST: 0.0.0.0
      HECATE_CORS__ENABLED: "true"
      HECATE_CORS__ALLOWED_ORIGINS: http://localhost:8081
    ports:
      - "127.0.0.1:8080:8080"
    stop_grace_period: 15s
    develop:
      watch:
        # A change of the dependencies rebuilds the image.
        - action: rebuild
          path: hecate.lock

  viewer:
    image: swaggerapi/swagger-ui:v5.18.2
    environment:
      URL: http://localhost:8080/openapi.json
    ports:
      - "127.0.0.1:8081:8080"
    depends_on:
      - app
```

Démarrez-le avec `docker compose -f compose.dev-layers.yaml up --watch`. La règle `develop.watch` exige Docker Compose
2.22 ou plus : quand `hecate.lock` change, Compose reconstruit l’image et redémarre l’application. Vos modifications de
`src/` n’exigent aucune reconstruction, puisque la source est montée. Lequel choisir ? Commencez par le premier
fichier. Passez au second quand l’installation au démarrage devient un tracas : beaucoup de dépendances, un rock qui se
compile, ou une équipe qui attend le démarrage.

## 4. Production : une image construite en deux étapes {#4-production-an-image-built-in-two-stages}

En production, rien n’est monté et rien n’est compilé. Vous construisez une image de l’application, vous la poussez vers
un registre, et le serveur l’exécute. Voici le `Dockerfile` du projet :

<!-- example: examples/bookshelf-shipped/Dockerfile -->
```dockerfile
# The image of the bookshelf, in two stages. The base images are Hecate 0.1.0,
# pinned by the digest of their manifest list: for another version, change the
# tag and the digest (`docker buildx imagetools inspect hecateframework/build:<tag>`).

# Stage 1: the build image has a C toolchain, so that `hecate install` can
# compile the rocks that need it.
FROM hecateframework/build:0.1.0-lua5.5-debian@sha256:29206258665202792ba9824dc4e8853b1847dff64800971049abec7e9260c56b AS build
WORKDIR /app
COPY --chown=hecate . .
# Exactly what hecate.lock records, nothing newer.
RUN hecate install --frozen

# Stage 2: the runtime image has the `hecate` executable and the CA
# certificates, and no compiler. It runs as the user `hecate`, not as root.
FROM hecateframework/runtime:0.1.0-lua5.5-debian@sha256:d839337d1947df6bcd70cdde21ae545e50770201d307a6dc8bd987818728257c
COPY --from=build --chown=hecate /app /app
# Inside a container the application listens on every interface; the
# platform decides who reaches the port.
ENV HECATE_ENV=production HECATE_HTTP__HOST=0.0.0.0
EXPOSE 8080
CMD ["hecate", "serve"]
```

La première étape copie le projet et installe les dépendances verrouillées. La seconde part de l’image d’exécution et
copie tout l’arbre `/app` de la première : l’image finale a votre code et ses dépendances, et pas de compilateur. Le
`.dockerignore` du projet garde `.git`, les tests et les fichiers locaux hors de la copie. `ENV` règle l’environnement du
conteneur : `production` sélectionne `config/production.lua` (plusieurs workers, une borne sur les connexions, une
période de grâce), et l’hôte est toutes les interfaces.

Construisez-la et poussez-la :

```sh
docker build -t registry.example.com/bookshelf:1.0.0 .
docker push registry.example.com/bookshelf:1.0.0
```

Le serveur l’exécute avec le `docker/compose/compose.prod.yaml` du dépôt de hecate. Copiez-le à côté d’un fichier
`app.env` qui contient la configuration de ce déploiement, et remplacez l’image par la vôtre :

<!-- example: docker/compose/compose.prod.yaml -->
```yaml
# Production: the application image that you build `FROM hecateframework/runtime` (two stages, see the guide), run read-only as the
# non-root user of the image, with no compiler, no viewer and no source mounted. Secrets and the deployment's settings come
# from a file outside the repository. TLS and the public port belong to the platform's reverse proxy or load balancer.
# Replace the image with yours, pinned by tag or digest. Guide: website/user/en/guide/ship-it/run-with-docker-compose.md
#
#   docker compose -f compose.prod.yaml up -d
services:
  app:
    image: registry.example.com/my-app:1.0.0
    restart: unless-stopped
    environment:
      HECATE_ENV: production
    env_file:
      # HECATE_* settings and secrets (a secret can be a file: HECATE_<KEY>_FILE). Never commit it.
      - app.env
    ports:
      # Loopback: the reverse proxy of the host forwards to it. Publish it elsewhere only on purpose.
      - "127.0.0.1:8080:8080"
    read_only: true
    tmpfs:
      - /tmp
    cap_drop:
      - ALL
    security_opt:
      - no-new-privileges:true
    # SIGTERM drains the requests in flight (ADR 0023): leave more time than the grace period of the application.
    stop_grace_period: 30s
```

```sh
docker compose -f compose.prod.yaml up -d
```

`-d` l’exécute en arrière-plan. Le fichier verrouille le conteneur, et chaque ligne a sa raison :

- `read_only: true` rend le système de fichiers racine en lecture seule, pour que du code qui s’est introduit ne puisse
  écrire aucun fichier, avec `tmpfs` pour `/tmp`, un espace de travail en mémoire.
- `cap_drop: ALL` retire les *capacités* Linux, les privilèges fins de root, et `no-new-privileges` interdit à un
  processus d’en acquérir. L’image s’exécute déjà sous un utilisateur sans privilèges.
- `restart: unless-stopped` redémarre le conteneur quand il échoue et après un redémarrage de la machine.
- `stop_grace_period` est le temps que Docker attend après avoir envoyé `SIGTERM` avant de tuer le conteneur.

La configuration et les secrets sont dans `app.env`, à côté du fichier Compose et hors du contrôle de version : des
variables `HECATE_*`, une par ligne. Un secret peut être un fichier à la place, `HECATE_<KEY>_FILE`, ce qui convient aux
secrets montés par votre plateforme. Le port est publié sur l’interface de boucle locale pour le proxy inverse de
l’hôte, qui possède le port public et les certificats : [Livrer sur un serveur](deliver-to-a-server.md) en montre un. Il
n’y a pas de visualiseur en production, et la route du contrat est désactivée sauf si l’application s’exécute en
`development` ou que vous réglez `openapi.enabled`.

Deux nombres vont ensemble. `docker compose stop` envoie `SIGTERM`, et l’application cesse d’accepter des connexions et
laisse finir les requêtes en cours pendant sa période de grâce, puis se termine. `config/production.lua` fixe cette
période à 20 secondes, plus courte que les 30 secondes de `stop_grace_period` : si Docker tuait le conteneur le
premier, les requêtes en cours seraient coupées. Il en va de même pour toute plateforme. `docker stop` seul attend 10
secondes par défaut et Kubernetes 30. Les workers d’un conteneur sont expliqués dans
[Déploiement multiprocessus](multi-process-deployment.md) ; `workers = "auto"` peut compter les cœurs de l’hôte et non
la limite de processeur de votre conteneur, donc si vous limitez ses processeurs, réglez vous-même
`HECATE_SERVER__WORKERS` sur un nombre.

## 5. Épingler les images

Chaque image est nommée par une étiquette, et une étiquette peut être déplacée. Pour un déploiement, épinglez par
*condensat* (*digest*, `image: name@sha256:...`) pour que les mêmes octets s’exécutent à chaque fois, et mettez à jour
les condensats volontairement, quand vous avez lu ce qui a changé.

## Pour aller plus loin

- [Rendre le contrat avec Docker Compose](render-the-contract-with-docker-compose.md) : le visualiseur du fichier de
  développement, et pourquoi un navigateur a besoin de CORS pour lire le contrat.
- [Déploiement multiprocessus](multi-process-deployment.md) : les workers dans le conteneur, `SIGTERM` et la période de
  grâce, et la route de santé qu’une plateforme sonde.
- [Livrer sur un serveur](deliver-to-a-server.md) : la même livraison sans conteneur, et le proxy inverse.
- [Définir les limites, les délais et TLS](http-limits-timeouts-and-tls.md) : les bornes que vous réglez avec `app.env`.
- [Configurer une application](../make-it-serious/configure-an-application.md) : les variables `HECATE_*` et les
  fichiers de secrets.
