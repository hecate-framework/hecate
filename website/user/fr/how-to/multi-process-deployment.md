---
description: Servir une application hecate avec plusieurs processus workers, l’arrêter en douceur, remplacer ses workers sans interruption et répondre aux contrôles de santé avec une simple route.
hecate: "0.x"
lua: "5.5"
order: 19
source_revision: a44423990706420b3704be1bc728283d68bfe69b
---

# Déploiement multiprocessus, arrêt en douceur et contrôles de santé

Ce guide montre comment servir une `Application` avec plusieurs processus, l’arrêter sans perdre de requêtes,
remplacer ses workers par du code neuf et répondre aux contrôles de santé d’une plateforme de conteneurs. Il est écrit
pour hecate 0.x et Lua 5.5. La conception qui le sous-tend est dans
[Service multiprocessus](../explanation/multi-process-serving.md).

## Démarrer plusieurs workers

Définissez `workers` au-dessus de 1, comme option d’`Application`, avec `hecate serve --workers 4`, ou avec la clé de
configuration `server.workers` (`HECATE_SERVER__WORKERS`). La clé vaut `"auto"` par défaut : un worker par cœur moins
un, et au moins 1 ; les fichiers générés `config/development.lua` et `config/test.lua` la fixent à 1. Le processus que
vous démarrez devient le [primaire](../reference/glossary.md#concurrency) (*primary*). Son `serve()` démarre autant de
[workers](../reference/glossary.md#concurrency), chacun étant le même programme relancé avec un rôle de worker dans son
environnement. Un worker construit la même application, et son propre `serve()` détecte le rôle et sert.

L’exemple `hello` du dépôt est un tel programme. `HELLO_WORKERS=4 lua main.lua` sert avec quatre workers :

<!-- example: examples/hello/main.lua -->
```lua
-- Starts the hello API: `lua main.lua` (port from HELLO_PORT, default 8080;
-- worker processes from HELLO_WORKERS, default 1; Ctrl+C stops it
-- gracefully). Run it from this directory, with the Hecate packages on
-- `package.path`.
-- With HELLO_WORKERS above 1 this process is the primary, and the
-- supervisor starts this same script again for each worker (ADR 0023): a
-- worker builds the same application and `serve` detects its role.
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local reactor = require("hecate.reactor")
-- Only for `kernel.supervisor.worker_role()`, not in the meta-module
-- `hecate`.
local kernel = require("hecate.kernel")
local log = require("hecate.log")
local hello = require("hello")

local port = tonumber(os.getenv("HELLO_PORT") or "") or 8080
local workers = math.tointeger(tonumber(os.getenv("HELLO_WORKERS") or "")) or 1
--- Logs each response on the standard error stream (the default logger):
--- the method, the path without the query string (the raw target can carry
--- secrets such as tokens), the status, the bytes sent and the duration.
---@param info hecate.http.ResponseInfo
local function log_response(info)
  local path = (info.target or "-"):match("^[^?]*")
  log.default():informational(("%s %s -> %d"):format(info.method or "-", path, info.status),
    { status = info.status, bytes = info.bytes, duration_ms = math.floor(info.duration * 1000 + 0.5) })
end

local app = hello.application({
  server = { host = "127.0.0.1", port = port, on_response = log_response },
  workers = workers, grace_timeout = 10,
})

-- `serve` logs the address it listens on, and returns once SIGINT or
-- SIGTERM has stopped it: the requests in flight finish within the grace
-- period (10 seconds here).
-- The role is read before `serve`, which takes it.
local primary = kernel.supervisor.worker_role() == nil
reactor.run(function() app:serve() end)
if primary then io.stdout:write("hello: stopped\n") end
```

Avant de démarrer un worker, le primaire démarre l’application une fois. Une erreur de configuration, un service
manquant ou une déclaration de route erronée est donc signalé une fois, par le primaire, et non une fois par worker. Le
primaire vérifie aussi les options de `server` avant de démarrer quoi que ce soit.

Le primaire relance un worker qui se termine, après un délai qui commence à 0,1 seconde et double jusqu’à 10 secondes.
Un worker qui ne signale pas qu’il est prêt dans les `ready_timeout` secondes (30 par défaut) est tué et compté comme un
plantage. Après 5 plantages en 60 secondes, `serve` lève une `SupervisorError` avec la raison `crash_loop` ; avec
l’option `on_crash_loop = "degrade"`, le primaire continue à relancer au délai le plus long.

Un worker démarre à partir de l’option `worker_command`, par défaut l’interpréteur, le script principal et les
arguments du primaire. Donnez `worker_command` lorsque le programme n’a pas été lancé comme un script, par exemple
lorsque Lua est embarqué.

## Choisir la stratégie d’écoute

`server.strategy` (ou l’option `strategy`) indique comment les workers obtiennent les connexions :

| Valeur | Comportement |
|---|---|
| `auto` (défaut) | le défaut de la plateforme : `round_robin` aujourd’hui |
| `round_robin` | le primaire accepte chaque connexion et la transmet au worker suivant ; fonctionne partout |
| `reuseport` | chaque worker accepte sur son propre socket ; exige une version de luv qui n’existe pas encore (OQ-43) |

Lorsque la stratégie choisie n’est pas prise en charge, le primaire journalise un avertissement et utilise
`round_robin`. Rien d’autre dans votre code ne dépend de la stratégie.

## Arrêter en douceur

Sur `SIGINT` ou `SIGTERM`, `serve` cesse d’accepter des connexions et laisse les requêtes en cours se terminer pendant
la [période de grâce](../reference/glossary.md#http) (*grace period*) : `server.grace_timeout` secondes (30 par
défaut ; `HECATE_SERVER__GRACE_TIMEOUT`), ou l’option `grace_timeout`. Ensuite il annule ce qui reste et rend la main.
Un second signal pendant la purge arrête immédiatement.

- Avec un seul processus, le serveur purge ses propres requêtes.
- Avec des workers, le primaire envoie à chaque worker un message `stop` avec la période de grâce, et tue ceux qui
  tournent encore une seconde après.
- Un worker ignore `SIGINT` et `SIGTERM` : un terminal les envoie à tout le groupe de processus, et seul le primaire
  décide. `kill` sur l’identifiant de processus d’un worker n’a aucun effet.

Les signaux sont surveillés par défaut. Avec `signals = false` (tests, embarquement), arrêtez l’application vous-même
avec `app:shutdown(grace_timeout?)` depuis un autre calcul. Gardez la période de grâce plus courte que le délai d’arrêt
de votre plateforme : `docker stop` attend 10 secondes par défaut, Kubernetes 30.

> [!WARNING] Windows
> Windows ne délivre jamais `SIGTERM`. Seul Ctrl+C (`SIGINT`) arrête en douceur. Un gestionnaire de services qui met fin
> au primaire avec `TerminateProcess` n’obtient aucun arrêt en douceur ; les workers voient leur tube de messages se
> fermer et purgent avec la période de grâce par défaut.

## Remplacer les workers par du code neuf

Un rechargement progressif remplace les workers un par un, sans qu’aucun worker ne manque à la rotation. Envoyez
`SIGHUP` au primaire, ou appelez `app:reload({ grace_timeout?, ready_timeout? })` depuis un calcul du primaire. Pour
chaque worker, le primaire démarre un processus neuf avec la même commande (il exécute donc le code présent sur le
disque), attend qu’il soit prêt, l’ajoute à la rotation, puis arrête l’ancien avec la période de grâce.

- Un remplaçant qui se termine ou n’est pas prêt à temps interrompt le rechargement : l’ancien worker continue à
  servir. Les workers déjà remplacés le restent.
- Un second rechargement pendant qu’un autre s’exécute, ou un rechargement pendant un arrêt, est refusé avec un
  avertissement. Un `SIGHUP` qui arrive après `SIGINT` ou `SIGTERM` est ignoré sans avertissement.
- Avec un seul processus, `SIGHUP` est ignoré. Sous Windows, il n’est pas surveillé.

Le rechargement journalise `reload_started`, puis `reload_done` ou `reload_failed`.

## Répondre aux contrôles de santé

hecate n’a pas de point de terminaison de santé intégré. Un contrôle de santé est une simple route qui répond `200`,
comme dans l’exemple `hello` :

```lua
local health = hecate.routes("health")
health:get("/health", {
  name = "health.check",
  responses = { [200] = schema.object({ status = schema.string() }) },
  action = function() return { status = "ok" } end,
})
```

Ce qu’elle dit à la plateforme :

- **Le processus sert des requêtes.** Avec des workers, la sonde atteint le worker qui reçoit la connexion, comme
  n’importe quelle requête.
- **Pendant un arrêt en douceur**, l’écouteur est fermé : une nouvelle sonde ne peut pas se connecter, tandis que les
  requêtes en cours se terminent. La plateforme voit l’instance partir avant son arrêt.

Ce qui n’existe pas encore :

- pas de sonde de disponibilité qui signale un worker en cours de purge, ou qui vérifie une base de données ou une
  autre dépendance (une action peut faire elle-même les vérifications voulues, bornées par `reactor.deadline`) ;
- pas de point de terminaison pour les compteurs que le primaire tient par worker (`Supervisor:counters()`, primaire
  uniquement) ;
- `hecate serve --workers N` définit `HECATE_SERVER__WORKERS` pour l’application ; l’application démarre elle-même ses
  workers, qu’elle soit lancée par `hecate serve` ou par `lua main.lua`.

## Voir aussi

- [Service multiprocessus](../explanation/multi-process-serving.md) : stratégies, tube de messages, limites.
- [Avant la mise en production](before-going-to-production.md) : workers, signaux et période de grâce.
- [Configurer une application](configure-an-application.md) : les clés `server.*`.
