---
description: Servir l’étagère à livres avec plusieurs processus workers, l’arrêter en douceur sans perdre une requête, remplacer ses workers par du nouveau code sans interruption, et répondre aux sondes de santé d’une plateforme de conteneurs avec une simple route.
order: 6
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Déploiement multiprocessus, arrêt en douceur et sondes de santé

*Comment exécuter mon application sur plusieurs cœurs, l’arrêter sans perdre de requêtes, la mettre à jour sans
interruption, et faire savoir à ma plateforme qu’elle est en vie ?*

Cette page est la recette. Elle suit un processus de son démarrage à son arrêt, avec l’étagère à livres de
`examples/bookshelf-shipped`. Si vous vous demandez pourquoi hecate exécute plusieurs processus qui ne partagent rien,
lisez [Service multiprocessus](multi-process-serving.md) : voici la version courte. Un processus utilise un cœur. Le
**primaire** est le processus que vous démarrez, et il démarre des **[workers](../../reference/glossary.md#concurrency)**,
des copies du même programme avec leur propre mémoire, qui servent les requêtes. Le primaire les supervise.

```mermaid
flowchart TD
    S["démarrage : hecate serve"] --> B["le primaire démarre l’application une fois"]
    B --> W["le primaire démarre N workers"]
    W --> R["les workers signalent qu’ils sont prêts"]
    R --> V["en service"]
    V -->|"SIGHUP"| U["rechargement progressif"]
    U --> V
    V -->|"SIGTERM, SIGINT"| D["période de grâce, puis sortie"]
```

## 1. Démarrer plusieurs workers

Réglez le nombre de workers dans la [configuration](../../reference/glossary.md#configuration), avec la clé
`server.workers`. La clé vaut `"auto"` par défaut : un worker par cœur moins un, et au moins un. Les configurations de
développement et de test d’un projet généré la règlent à `1`. La production est l’environnement par défaut, et l’étagère
à livres la règle explicitement dans `config/production.lua` :

<!-- example: examples/bookshelf-shipped/config/production.lua -->
```lua
-- Configuration of the production environment (the default one): several
-- workers, a bound on the connections, a grace period shorter than the stop
-- timeout of the platform. The address and the secrets of the deployment
-- come from HECATE_* variables.
return {
  http = { max_connections = 800 },
  server = { workers = "auto", grace_timeout = 20 },
}
```

Il y a trois façons de régler ce nombre, de la plus faible à la plus forte : un fichier de `config/`, la variable
`HECATE_SERVER__WORKERS=4`, et l’option `workers` de `Application` dans le code, qui l’emporte. `hecate serve --workers
4` règle la variable pour l’application. Le `main.lua` que vous avez vu dans
[la première page de cette partie](http-limits-timeouts-and-tls.md#3-set-the-limits-of-the-bookshelf)
ne change pas : le processus que vous démarrez devient le primaire quand `workers` dépasse 1, et il démarre autant de
workers, chacun étant le même programme redémarré avec un rôle de worker dans son environnement. Un worker construit la
même application, et son propre `serve()` détecte le rôle et sert.

Essayez-le depuis le répertoire du projet, avec un port libre sur votre machine :

```sh
HECATE_SERVER__WORKERS=2 HECATE_HTTP__PORT=18080 lua main.lua
```

Le primaire journalise ce qu’il fait (les lignes sont raccourcies ; les heures et les champs supplémentaires sont omis) :

```text
NOTICE kernel.Application: starting 2 workers (strategy round_robin)
INFORMATIONAL http.Server: listening on 127.0.0.1:18080 (loopback only)
INFORMATIONAL http.Server: listening on 127.0.0.1:18080 (loopback only)
```

Remarquez la première ligne : deux workers et une stratégie, `round_robin`, qui est la façon dont le primaire transfère
les connexions aux workers ([Service multiprocessus](multi-process-serving.md#4-how-the-workers-get-their-connections)
l’explique). Les deux lignes « listening » sont les workers : chacun a construit son propre serveur.

Avant de démarrer un worker, le primaire démarre l’application une fois. Une erreur de configuration, un service
manquant ou une déclaration de route erronée est donc signalée une fois, par le primaire, et pas une fois par worker. Le
primaire vérifie aussi les options `server` avant de rien démarrer : une faute de frappe dans une limite arrête le
démarrage, au lieu de faire échouer les workers un par un.

### Quand un worker meurt

Le primaire redémarre un worker qui se termine, après un délai qui commence à 0,1 seconde et double jusqu’à 10 secondes.
Un worker qui ne signale pas qu’il est prêt dans les `ready_timeout` secondes (30 par défaut) est tué et compté comme un
plantage. Après 5 plantages en 60 secondes, `serve` lève une `SupervisorError` avec la raison `crash_loop` : un programme
qui plante au démarrage n’est pas redémarré indéfiniment. Avec l’option `on_crash_loop = "degrade"`, le primaire continue
de redémarrer au délai le plus long à la place.

Un worker démarre à partir de l’option `worker_command`, qui vaut par défaut l’interpréteur, le script principal et les
arguments du primaire. Donnez-la quand le programme n’a pas été démarré comme un script, par exemple quand Lua est
embarqué dans un autre programme.

## 2. Choisir la stratégie d’écoute

`server.strategy`, ou l’option `strategy`, dit comment les workers obtiennent leurs connexions. Les valeurs sont `auto`
(la valeur par défaut), `round_robin` et `reuseport`. `auto` vaut `round_robin` aujourd’hui. `round_robin` : le primaire
accepte chaque connexion et la transfère au worker suivant, et cela fonctionne partout. `reuseport` : chaque worker
accepte sur son propre socket ; elle exige une version de la bibliothèque luv qui n’existe pas encore. Quand la
stratégie choisie n’est pas prise en charge, le primaire journalise un avertissement et utilise `round_robin`. Rien
d’autre dans votre code ne dépend de la stratégie.

> [!NOTE] Pour aller plus loin : les deux stratégies
> [Service multiprocessus](multi-process-serving.md) explique les deux, avec la mesure qui les a fait choisir, le coût du
> transfert dans le primaire, et pourquoi `reuseport` ne vaut que pour les serveurs Linux qui prennent des milliers de
> nouvelles connexions par seconde.

## 3. Arrêter en douceur

Arrêter mal un serveur coupe les requêtes en cours : un client qui attendait sa réponse reçoit une connexion rompue. Un
arrêt *en douceur* le fait dans l’ordre. Le serveur cesse d’accepter de nouvelles connexions, laisse finir les requêtes
en cours, et seulement ensuite se termine. Le temps qu’il s’accorde est la **[période de grâce](../../reference/glossary.md#http)**.

```mermaid
sequenceDiagram
    participant O as plateforme ou Ctrl+C
    participant P as primaire
    participant W as workers
    O->>P: SIGTERM (ou SIGINT)
    P->>W: stop, avec la période de grâce
    Note over W: ferment l’écouteur,<br/>finissent les requêtes en cours
    W->>P: sortie
    P->>O: sortie
    Note over P,W: après la période de grâce, ce qui reste est annulé,<br/>et un worker encore en cours est tué une seconde plus tard
```

Sur `SIGINT` (Ctrl+C) ou `SIGTERM` (ce qu’envoient `docker stop`, `systemctl stop` et Kubernetes), `serve` cesse
d’accepter des connexions et laisse finir les requêtes en cours pendant `server.grace_timeout` secondes. La valeur par
défaut est 30 (`HECATE_SERVER__GRACE_TIMEOUT`), et l’étagère à livres règle 20. Puis il annule ce qui reste et rend la
main. Un second signal pendant la vidange arrête aussitôt.

- Avec un seul processus, le serveur vide ses propres requêtes.
- Avec des workers, le primaire envoie à chaque worker un message `stop` avec la période de grâce, et tue ceux qui
  s’exécutent encore une seconde après.
- Un worker ignore `SIGINT` et `SIGTERM` : un terminal les envoie à tout le groupe de processus, et seul le primaire
  décide. `kill` sur l’identifiant de processus d’un worker ne fait rien.

Le primaire journalise la fin d’une exécution :

```text
NOTICE kernel.Application: signal received, shutting down gracefully
```

Les signaux sont surveillés par défaut. Dans les tests, ou quand vous embarquez l’application, passez `signals = false`
et arrêtez-la vous-même avec `app:shutdown(grace_timeout?)` depuis un autre calcul, comme le font les scripts de
`tour/`. Gardez la période de grâce **plus courte que le délai d’arrêt de votre plateforme** : si la plateforme tue le
conteneur la première, les requêtes en cours sont coupées quand même. `docker stop` attend 10 secondes par défaut,
Kubernetes 30, l’unité produite par `hecate generate systemd` 35, et le `stop_grace_period` du fichier Compose de
[Exécuter une application avec Docker Compose](run-with-docker-compose.md#4-production-an-image-built-in-two-stages)
est de 30. C’est pourquoi la configuration de production de l’étagère à livres dit 20.

> [!WARNING] Windows
> Windows ne délivre jamais `SIGTERM`. Seul Ctrl+C (`SIGINT`) arrête en douceur. Un gestionnaire de services qui termine
> le primaire avec `TerminateProcess` n’obtient aucun arrêt en douceur. Les workers voient leur tube de messages se
> fermer et se vident avec la période de grâce par défaut.

## 4. Remplacer les workers par du nouveau code {#4-replace-the-workers-with-new-code}

Un **rechargement progressif** remplace les workers un par un, sans qu’aucun worker manque à la rotation, de sorte que le
nouveau code sert pendant que l’ancien sert encore. Envoyez `SIGHUP` au primaire : `systemctl reload bookshelf` le fait,
ou `kill -HUP <pid of the primary>`. Dans le code, appelez `app:reload({ grace_timeout?, ready_timeout? })` depuis un
calcul du primaire.

```mermaid
sequenceDiagram
    participant P as primaire
    participant N as nouveau worker
    participant O as ancien worker
    P->>N: démarre (le code sur le disque maintenant)
    N->>P: prêt
    Note over P: le nouveau worker entre dans la rotation
    P->>O: stop, avec la période de grâce
    O->>P: sortie
    Note over P,O: puis la même chose pour le worker suivant
```

Pour chaque worker, le primaire démarre un processus neuf à partir de la même commande, attend qu’il soit prêt, l’ajoute
à la rotation, puis arrête l’ancien avec la période de grâce. Le rechargement des deux workers ci-dessus journalise :

```text
NOTICE kernel.Application: reloading the workers
INFORMATIONAL kernel.Supervisor: the replacement is ready (worker 1)
INFORMATIONAL kernel.Supervisor: stopping the replaced worker (worker 1)
INFORMATIONAL kernel.Supervisor: the replaced worker has exited (worker 1)
INFORMATIONAL kernel.Supervisor: the replacement is ready (worker 2)
INFORMATIONAL kernel.Supervisor: stopping the replaced worker (worker 2)
INFORMATIONAL kernel.Supervisor: the replaced worker has exited (worker 2)
NOTICE kernel.Application: workers reloaded
```

Remarquez l’ordre : chaque remplaçant est *prêt* avant que son prédécesseur soit *arrêté*. À aucun moment un worker ne
manque.

- Un remplaçant qui se termine ou n’est pas prêt à temps interrompt le rechargement : l’ancien worker continue de servir,
  et les workers déjà remplacés le restent. Le journal dit `reload_failed`.
- Un second rechargement pendant qu’un autre s’exécute, ou un rechargement pendant un arrêt, est refusé avec un
  avertissement. Un `SIGHUP` qui arrive après `SIGINT` ou `SIGTERM` est ignoré sans avertissement.
- Avec un seul processus, `SIGHUP` est ignoré. Sous Windows, il n’est pas surveillé.

Un rechargement remplace les *processus*, et chaque nouveau exécute le code présent sur le disque dans le répertoire où
s’exécute le primaire. Il prend en compte les fichiers modifiés dans ce répertoire. Il ne suit pas un nouveau lien
`current` d’un [répertoire de livraison](deliver-to-a-server.md#4-deploy-a-release) : pour passer à une
autre livraison, redémarrez le service.

## 5. Répondre aux sondes de santé

Une plateforme de conteneurs demande à chaque instance « es-tu en vie ? » et n’envoie du trafic qu’à celles qui disent
oui. hecate n’a pas de point d’accès de santé intégré. Une sonde de santé est une simple route qui répond `200`, et
l’étagère à livres en a une dans `src/bookshelf/init.lua` :

<!-- example: examples/bookshelf-shipped/src/bookshelf/init.lua -->
```lua
-- The application of bookshelf: a health check, the authors and the books.
local schema = require("hecate.schema")
local hecate = require("hecate")
local authors = require("bookshelf.authors")
local books = require("bookshelf.books")
local catalogue = require("bookshelf.catalogue")

local app = {}

--- The route module of the health check.
---@return hecate.kernel.RouteModule
function app.health_routes()
  local health = hecate.routes("health")
  health:get("/health", {
    name = "health.check",
    summary = "Liveness probe",
    responses = { [200] = schema.object({ status = schema.string() }) },
    action = function() return { status = "ok" } end,
  })
  return health
end

--- The route modules of the application over a catalogue.
---@param shelf? shipped.Store  default: a new, empty catalogue
---@return hecate.kernel.RouteModule[]
function app.routes(shelf)
  shelf = shelf or catalogue.new()
  return { app.health_routes(), authors.routes(shelf), books.routes(shelf) }
end

--- Builds the application. `options` are those of `hecate.Application`.
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.Application
function app.application(options)
  -- The contract is served at `/openapi.json` in development only (the
  -- default of the `openapi` option), for the viewer of the guide.
  local merged = {
    routes = app.routes(),
    openapi = { info = { title = "bookshelf", version = "0.1.0" } },
  }
  for key, value in pairs(options or {}) do merged[key] = value end
  return hecate.Application(merged)
end

return app
```

`curl http://127.0.0.1:8080/health` répond `{"status":"ok"}`. Pointez la sonde de votre plateforme dessus : le
`healthcheck` d’un service Compose, le `livenessProbe` de Kubernetes, la sonde de santé d’un répartiteur de charge. Elle
dit deux choses à la plateforme :

- **Le processus sert des requêtes.** Avec des workers, la sonde atteint celui qui reçoit la connexion, comme toute
  requête.
- **Pendant un arrêt en douceur, l’écouteur est fermé.** Une nouvelle sonde ne peut pas se connecter, pendant que les
  requêtes en cours finissent. La plateforme voit l’instance partir avant qu’elle s’arrête.

Ce qui n’existe pas encore :

- une sonde de disponibilité qui signale un worker en cours de vidange, ou vérifie une base de données ou une autre
  dépendance. Une action peut faire elle-même les vérifications dont vous avez besoin, bornées avec `reactor.deadline` ;
- un point d’accès pour les compteurs que le primaire tient par worker (`Supervisor:counters()`, dans le primaire
  seulement).

## Pour aller plus loin

- [Service multiprocessus](multi-process-serving.md) : pourquoi les workers ne partagent rien, les deux stratégies, et le
  tube de messages que le primaire utilise pour leur parler.
- [Livrer sur un serveur](deliver-to-a-server.md) : `systemctl reload` et `stop`, et les répertoires de livraison.
- [Exécuter une application avec Docker Compose](run-with-docker-compose.md) : les mêmes signaux dans un conteneur, et le
  `stop_grace_period` qui va avec la période de grâce.
- [Définir les limites, les délais et TLS](http-limits-timeouts-and-tls.md) : les bornes que chaque worker applique.
- [Configurer une application](../make-it-serious/configure-an-application.md) : les clés `server.*` et les couches qui
  les règlent.
- [Avant la mise en production](../make-it-serious/before-going-to-production.md) : la liste de contrôle pour les
  workers, les signaux et la période de grâce.
