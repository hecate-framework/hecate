---
description: La conception du service multiprocessus dans hecate (ADR 0023) : workers sans état partagé, un primaire, deux stratégies d’écoute et un tube de messages, et ce qui existe aujourd’hui.
order: 7
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

# Service multiprocessus

Cette page explique comment hecate utilise plusieurs processus pour servir des requêtes, et pourquoi. La conception est l’ADR 0023 (acceptée le 2026-10-18). Pour la recette, lisez
[Déploiement multi-processus, arrêt en douceur et sondes de santé](multi-process-deployment.md).

> [!NOTE] Ce qui existe aujourd’hui
> Les primitives de `hecate.reactor` (`reactor.spawn`, `reactor.ipc`) et la politique de `hecate.kernel` existent : le
> superviseur, la stratégie `round_robin`, les clés `server.workers` et `server.strategy`, l’arrêt en douceur et le
> rechargement progressif. Deux éléments manquent. La stratégie `reuseport` est écrite mais attend la prise en charge
> par luv (OQ-43). Il n’y a pas encore de commande `hecate serve --workers` : une `Application` démarre elle-même ses
> workers. La section [Ce qui existe aujourd’hui](#what-exists-today) liste chaque élément.

## Pourquoi des processus

Un processus hecate exécute un état Lua et un [réacteur](../../reference/glossary.md#concurrency) (*reactor*), la boucle
d’événements qui ordonnance ses [coroutines](../../reference/glossary.md#concurrency). Les coroutines partagent cet état et
s’exécutent une à la fois : un processus utilise donc un seul cœur de processeur.

Pour utiliser plusieurs cœurs, hecate lance plusieurs processus, pas plusieurs threads dans un processus. Des threads
exigeraient un état Lua chacun. Chaque message entre eux demanderait une sérialisation, et chaque module natif devrait
être sûr vis-à-vis des threads.

Le service multiprocessus fait partie de la conception dès le départ. Il doit être rapide sous Linux, où tourneront la
plupart des serveurs. macOS et Windows doivent fonctionner et être corrects, mais ils ne décident jamais de la
conception du chemin Linux.

## Workers sans état partagé

Un serveur est un [primaire](../../reference/glossary.md#concurrency) (*primary*), le processus qui démarre et supervise
les autres, et *N* [workers](../../reference/glossary.md#concurrency), les processus qui servent les requêtes. Un worker est
le même programme relancé avec un rôle de worker. Il a son propre état Lua, son propre réacteur et ses propres
connexions.

*N* est `server.workers`. Sa valeur par défaut est `"auto"` (OQ-122) : un worker par cœur moins un (au moins 1), afin
qu’un cœur reste au primaire et au système. `1` est un seul processus qui sert seul, ce que définissent les
configurations de développement et de test générées. Une `Application` construite sans configuration et sans option
`workers` sert avec un seul processus.

Rien n’est partagé entre les workers. L’état qui doit l’être vit hors des processus, dans une base de données ou dans
Redis. hecate n’offre aucune mémoire partagée.

Le primaire démarre les workers, attend que chacun dise qu’il est prêt, redémarre celui qui plante, et les arrête. Une
connexion reste sur le worker qui l’a prise. Cela équilibre le nombre de *connexions*, mais pas la *charge* : un worker
qui a plusieurs connexions de longue durée peut être plus occupé que les autres.

## Mécanisme et politique

Le travail est réparti entre deux paquets.

- `hecate.reactor` contient le mécanisme, les primitives propres à chaque plateforme : `reactor.spawn`, `reactor.ipc` et
  l’option `reuseport`. Elles ne savent rien des serveurs.
- `hecate.kernel` contient la politique : le superviseur dans le primaire et les stratégies d’écoute. Le superviseur
  démarre les workers, attend qu’ils soient prêts, les redémarre avec un recul exponentiel et une limite de boucle de
  plantages, surveille les signaux, et exécute le rechargement progressif et l’arrêt en douceur.

## Stratégies d’écoute

Une [stratégie d’écoute](../../reference/glossary.md#concurrency) (*listening strategy*) décide d’où un worker obtient ses
connexions. C’est la seule partie de la conception qui dépend de la plateforme. Tout ce qui est au-dessus, le serveur,
le routeur et les actions, est identique pour chaque stratégie. Il y en a deux.

| Stratégie | Qui accepte | Primaire sur le chemin des données | Par défaut sur |
|---|---|---|---|
| `reuseport` | chaque worker, sur son propre socket lié avec `SO_REUSEPORT` | non | Linux |
| `round_robin` | le primaire, qui passe chaque connexion acceptée au worker suivant | oui, pour accepter et transférer seulement | macOS et Windows, et le repli partout |

La colonne « Par défaut sur » est la conception. Aujourd’hui, `reuseport` n’est pris en charge sur aucune plateforme :
`auto` choisit donc `round_robin` sous Linux aussi (voir [`reuseport` ne fonctionne pas encore](#reuseport-does-not-work-yet)).

`server.strategy` vaut `auto`, qui choisit la valeur par défaut de la plateforme, ou le nom d’une stratégie. Quand la
stratégie choisie n’est pas prise en charge, le serveur se replie sur `round_robin`, qui fonctionne partout, et
journalise un avertissement avec la raison.

### Pourquoi ces deux-là

La conception repose sur une mesure faite sur les trois plateformes, avec quatre workers.

- **`reuseport`** a équilibré uniformément sous Linux. Sous macOS, un worker a pris toutes les connexions. Il n’existe
  pas sous Windows. C’est le bon choix sous Linux et nulle part ailleurs.
- **Un socket d’écoute partagé par tous les workers** a mal équilibré sous Linux et macOS, et sous Windows un worker a
  pris toutes les connexions. Il n’équilibre nulle part : il n’est donc pas proposé.
- **Le primaire accepte et passe chaque connexion** a équilibré parfaitement sur les trois plateformes, sans code natif.
  Pour des connexions de longue durée et jusqu’à environ 10 000 nouvelles connexions par seconde, il a été aussi rapide
  que `reuseport`.

Le [transfert](../../reference/glossary.md#concurrency) (*hand-over*) a un coût dans le primaire : environ 37 microsecondes
par nouvelle connexion. Cela place le plafond près de 27 000 nouvelles connexions par seconde sur la machine de test.
Sous Windows, le transfert est plus lent, environ 3 300 connexions par seconde.

Une première mesure montrait un écart sous Linux. Il venait d’un générateur de charge qui partageait le cœur du
primaire, et il a disparu quand le générateur a tourné dans son propre processus.

`round_robin` est donc la valeur par défaut là où `reuseport` n’équilibre pas, et le repli. `reuseport` ne compte que
sous Linux, pour un serveur qui ouvre plus d’environ 10 000 nouvelles connexions par seconde. Un serveur qui réutilise
ses connexions n’en a pas besoin.

## Le tube de messages

Chaque worker a un [tube de messages](../../reference/glossary.md#concurrency) (*message pipe*) vers le primaire : une
connexion délimitée en trames entre les deux processus, qui transporte des messages sous forme de chaînes et,
éventuellement, un flux. Il est identique sur toutes les plateformes et jamais sur le chemin des données.

| Message | Sens | Signification |
|---|---|---|
| `ready` | du worker au primaire | le worker est prêt à servir |
| `counters <requests> <connections>` | du worker au primaire | les compteurs du worker |
| `stop <seconds>` | du primaire au worker | s’arrêter, avec la période de grâce en secondes |
| `connection`, avec un flux | du primaire au worker | une connexion transférée (`round_robin`) |
| `received` | du worker au primaire | le worker a sorti le flux du message (`round_robin`) |

Le nom `reload` est réservé et inutilisé.

Les règles du protocole :

- Un worker envoie `counters` au plus une fois par seconde, et seulement quand une valeur a changé. Aujourd’hui,
  `connections` est le nombre de connexions que le worker a acceptées du primaire. `requests` est inconnu (`-`), car le
  serveur HTTP ne tient pas encore de compteur de requêtes. Le primaire garde les dernières valeurs de chaque worker et
  ignore un message mal formé.
- Un worker qui n’envoie pas `ready` dans les `ready_timeout` secondes (30 par défaut) suivant son démarrage est tué et
  compté comme un plantage : le recul du redémarrage et la limite de plantages s’appliquent.
- Un worker qui voit le tube se fermer sait que le primaire est mort. Il vide ses requêtes et sort. Aucune protection
  propre à une plateforme contre les orphelins n’est nécessaire.
- Le primaire ne signale jamais directement un worker. Il envoie `stop`, et tue le processus une seconde après la
  période de grâce s’il tourne encore. Cela se comporte de la même façon sous Windows, où les signaux POSIX n’existent
  pas.

Avec `round_robin`, le même tube transporte les connexions : `Peer:send` passe un `TcpStream` à un worker, avec un
message. Le primaire garde sa propre copie de chaque flux ouverte jusqu’à ce que le worker réponde `received`. Le worker
l’envoie dès qu’il a sorti le flux du message, qu’il l’ait mis en file ou refusé. Le primaire ferme ce qu’il détient
encore quand le tube se termine, ou quand le worker sort ou est tué.

La raison de cette copie est une propriété de macOS. Un flux en transit dans un tube de messages n’est détenu par aucun
processus, et macOS le jette quand un autre socket Unix se ferme. Cela réinitialiserait une connexion pendant un
rechargement progressif. Les flux détenus pour un worker sont bornés par les connexions en transit vers lui.

## Arrêt et rechargement

Un worker qui s’arrête ferme son écouteur et laisse les requêtes en cours se terminer pendant la
[période de grâce](../../reference/glossary.md#http) (*grace period*). Puis il annule ce qui reste.

- Avec `round_robin`, le primaire cesse de passer des connexions à un worker en cours de vidage : rien n’est perdu.
- Avec `reuseport`, le noyau réinitialise les connexions en file dans le backlog d’un socket qui se ferme. Un
  rechargement progressif démarre donc le worker de remplacement, attend son `ready`, puis arrête l’ancien. Il garde au
  plus un worker hors service à la fois. Cette limite est documentée, pas cachée.

Le rechargement progressif remplace les workers par du nouveau code. Il existe dans `kernel` : `Supervisor:reload`,
`SIGHUP` dans le primaire, ou `Application:reload`, qui prend une seule table d’options, `{ grace_timeout?,
ready_timeout? }`. Il remplace les workers par redémarrage, un à la fois, et n’envoie aucun message `reload` : ce nom
reste réservé.

Les workers héritent de tout l’environnement du primaire, plus les variables `HECATE_WORKER_*` de leur rôle. Un worker
refuse une stratégie, un port, un hôte ou un backlog mal formé dans ces variables.

## Ce qui existe aujourd’hui {#what-exists-today}

| Élément | État |
|---|---|
| `reactor.spawn`, `Process` (`wait`, `kill`, `pid`) | Implémenté. |
| `reactor.ipc` : `Peer:send`, `Peer:receive`, passage de handles, `ipc.parent()` | Implémenté. |
| Option TCP `reuseport`, `reactor.supports_reuseport()` | Implémenté, mais voir ci-dessous. |
| Superviseur : disponibilité, redémarrage, arrêt en douceur, rechargement progressif (`kernel`) | Implémenté. |
| Stratégie `round_robin`, clés de configuration `server.workers` et `server.strategy` | Implémenté. |
| Stratégie `reuseport` | Écrite, attend la prise en charge par luv (voir ci-dessous). |
| `hecate serve --workers` | Non implémenté (paquet `cli`, phase 3). |
| Compteurs du protocole de contrôle | Implémenté (connexions ; les requêtes ne sont pas encore comptées). |
| Suite de conformité des stratégies sur trois plateformes | Non implémenté. |

### `reuseport` ne fonctionne pas encore {#reuseport-does-not-work-yet}

L’option TCP `reuseport` exige une version de luv qui l’expose pour TCP. luv 1.53, la version sur laquelle hecate est
figé, ne le fait pas (OQ-43). Le réacteur le dit au lieu d’ignorer l’option :

```lua
local core = require("hecate.core")
local reactor = require("hecate.reactor")

print(reactor.supports_reuseport())
-- Prints: false
reactor.run(function()
  local ok, err = pcall(reactor.listen_tcp, "127.0.0.1", 0, { reuseport = true })
  print(ok, core.name(err), err.context.errno)
  -- Prints: false	TransportError	ENOTSUP
end)
```

Tant que luv ne la prend pas en charge, `auto` choisit aussi `round_robin` sous Linux. Le cadre reste complet, et aussi
rapide pour les connexions réutilisées.

Là où l’option est prise en charge, elle ne dit rien de l’équilibrage : macOS accepte l’indicateur et n’équilibre pas.

Pour assembler une version artisanale avec ces primitives, suivez
[Lancer des processus enfants et se passer des connexions](../concurrency-and-processes/run-processes-and-pass-connections.md).
Vous écrivez alors vous-même la supervision.

## Limites

- Un worker ignore `sigterm` et `sigint`, parce qu’un terminal les envoie à tout le groupe de processus.
  `kill <pid du worker>` ne fait rien : seul le primaire arrête un worker.
- Windows ne délivre jamais `sigterm` et ne surveille pas `sighup`. Un gestionnaire de services qui arrête le primaire
  avec `TerminateProcess` n’obtient aucun arrêt en douceur. Les workers voient le tube de messages se fermer et vident
  leurs requêtes avec la période de grâce par défaut.
- Sous Linux, `SO_REUSEPORT` permet à tout processus du même utilisateur de lier le même port et de prendre une part des
  connexions. Sur un hôte partagé, `round_robin` est le choix le plus sûr.

## Hors périmètre

Ces points ne font pas partie de la conception :

- les threads pour servir les requêtes ;
- l’affinité de session : un worker ne peut pas passer une connexion vivante à un autre worker, si bien que les
  connexions WebSocket restent là où elles ont commencé ;
- les mises à jour binaires sans interruption par héritage de descripteurs vers un nouveau binaire.

## Voir aussi

- [Déploiement multi-processus, arrêt en douceur et sondes de santé](multi-process-deployment.md)
- [Lancer des processus enfants et se passer des connexions](../concurrency-and-processes/run-processes-and-pass-connections.md)
- [Le modèle de transport](../down-to-the-network/transport-model.md)
- Référence : [`reactor.spawn`](../../reference/reactor/functions/spawn.md),
  [`reactor.ipc`](../../reference/reactor/ipc.md),
  [`reactor.supports_reuseport`](../../reference/reactor/functions/supports_reuseport.md),
  [`reactor.listen_tcp`](../../reference/reactor/functions/listen_tcp.md)
