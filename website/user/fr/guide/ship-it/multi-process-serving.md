---
description: Pourquoi hecate sert les requêtes avec plusieurs processus qui ne partagent rien - un processus utilise un cœur, donc un primaire démarre des workers - comment les workers obtiennent leurs connexions (les deux stratégies d’écoute), comment le primaire leur parle, et ce qui existe aujourd’hui.
order: 5
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Service multiprocessus

*Mon serveur utilise un cœur d’une machine qui en a huit. Pourquoi, et comment hecate utilise-t-il les autres ?*

Cette page est l’explication derrière [Déploiement multiprocessus](multi-process-deployment.md), qui est la recette.
Lisez-la d’abord si vous vous demandez pourquoi la conception est ce qu’elle est. Vous n’en avez pas besoin pour
démarrer plusieurs workers : un réglage suffit. La conception est consignée dans
l’[ADR 0023](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0023-multi-process-serving.md).

## 1. Un processus, un cœur

Un processus hecate exécute un état Lua et un [réacteur](../../reference/glossary.md#concurrency) : la boucle qui attend
les événements du réseau et réveille les [coroutines](../../reference/glossary.md#concurrency) qui les attendent. Des
milliers de connexions peuvent être ouvertes à la fois, parce qu’une coroutine qui attend des E/S ne coûte presque rien.
Mais les coroutines partagent l’unique état Lua et s’exécutent **une à la fois**. Pendant que l’une calcule, les autres
attendent. Un processus utilise donc un cœur de la machine, quel que soit le nombre de connexions qu’il tient.

Une action qui passe son temps à attendre une base de données ou un autre service est le cas courant, et un processus la
sert bien. Quand la charge est un calcul lourd, ou quand un cœur ne suffit simplement pas à tenir le nombre de requêtes
par seconde, il faut plus de cœurs.

Pensez à un restaurant. Une cuisine avec un cuisinier sert beaucoup de tables, parce que le cuisinier lance un plat,
attend le four, et en lance un autre : c’est le réacteur. Quand le cuisinier est occupé en permanence, on ne le rend pas
plus rapide, on ouvre une seconde cuisine avec son propre cuisinier.

## 2. Plusieurs processus, sans rien partager

hecate ouvre d’autres cuisines : il exécute **plusieurs processus**, pas plusieurs fils dans un processus. Des fils
partageraient un état Lua, ce qui exige un verrou autour de tout, ou bien chaque fil aurait besoin de son propre état,
et alors chaque message entre eux doit être sérialisé et chaque module natif doit être sûr vis-à-vis des fils. Les
processus sont plus simples et plus solides : un plantage de l’un ne touche pas les autres.

Un serveur est alors un **[primaire](../../reference/glossary.md#concurrency)**, le processus qui démarre et supervise
les autres, et *N* **[workers](../../reference/glossary.md#concurrency)**, les processus qui servent les requêtes.

```mermaid
flowchart TD
    P["primaire<br/>démarre, supervise"] -->|"tube de messages"| W1["worker 1<br/>état Lua et réacteur propres"]
    P -->|"tube de messages"| W2["worker 2<br/>état Lua et réacteur propres"]
    P -->|"tube de messages"| W3["worker 3<br/>état Lua et réacteur propres"]
    C["clients"] --> P
```

Un worker est le même programme redémarré, avec un rôle de worker dans son environnement. Il construit la même
application et sert avec son propre état, son propre réacteur et ses propres connexions. Les workers **ne partagent
rien** : ni mémoire, ni objets, ni compteurs. C’est le choix central de la conception, et il a une conséquence qu’il
faut prévoir. L’état qui doit être partagé vit hors des processus : dans une base de données, dans Redis. hecate n’offre
aucune mémoire partagée. Un compteur dans une table Lua est le compteur d’un seul worker. Un cache est le cache d’un
seul worker. Deux requêtes du même client peuvent être servies par deux workers différents.

*N* est la clé `server.workers`. Sa valeur par défaut est `"auto"` : un worker par cœur moins un, et au moins un, pour
qu’un cœur reste au primaire et au système. `1` est un processus qui sert seul, sans primaire et sans supervision, ce que
règlent les configurations de développement et de test générées. Une application construite sans configuration et sans
option `workers` sert avec un seul processus.

Le primaire fait quatre choses. Il démarre les workers. Il attend que chacun dise qu’il est prêt. Il redémarre un worker
qui plante. Et il les arrête tous sur demande. Une connexion reste sur le worker qui l’a prise. Cela équilibre le nombre
de *connexions*, pas la quantité de *charge* : un worker avec plusieurs longues connexions peut être plus occupé que les
autres.

## 3. Mécanisme et politique

Le travail est réparti entre deux paquets, selon une ligne classique : le mécanisme, puis la politique.

- `hecate.reactor` a le **mécanisme** : les primitives qui dépendent de la plateforme. `reactor.spawn` démarre un
  processus du système d’exploitation, `reactor.ipc` fabrique un tube de messages entre processus, et une option TCP
  `reuseport` permet à des processus de partager un port. Ils ne savent rien des serveurs.
  [Lancer des processus et transmettre des connexions](../concurrency-and-processes/run-processes-and-pass-connections.md)
  les utilise à la main.
- `hecate.kernel` a la **politique** : le superviseur dans le primaire et les stratégies d’écoute. Le superviseur démarre
  les workers, attend leur disponibilité, les redémarre avec un délai croissant et une limite sur les boucles de
  plantage, surveille les signaux, et exécute le rechargement progressif et l’arrêt en douceur.

Une application ne voit que la politique, par les clés `server.workers` et `server.strategy`.

## 4. Comment les workers obtiennent leurs connexions {#4-how-the-workers-get-their-connections}

Un client se connecte à une adresse, disons le port 8080. Plusieurs processus doivent servir ce seul port. Une
**[stratégie d’écoute](../../reference/glossary.md#concurrency)** décide comment les workers obtiennent des connexions.
C’est la seule partie de la conception qui dépend de la plateforme. Tout ce qui est au-dessus, le serveur, le routeur et
les actions, est identique pour toutes les stratégies. Il y en a deux.

**`round_robin` : le primaire accepte et transfère.** Le primaire écoute sur le port, accepte chaque connexion, et la
passe au worker suivant à tour de rôle, par le tube de messages. Ce passage s’appelle un
[transfert](../../reference/glossary.md#concurrency). Il fonctionne sur toutes les plateformes et équilibre parfaitement.
Son prix est que le primaire est sur le chemin de chaque *nouvelle* connexion (pas des requêtes qui suivent sur la même
connexion).

```mermaid
sequenceDiagram
    participant C as client
    participant P as primaire
    participant W as worker
    C->>P: se connecte
    P->>P: accepte
    P->>W: transfère la connexion (tube de messages)
    C->>W: requêtes, puis réponses
```

**`reuseport` : chaque worker accepte.** Linux permet à plusieurs sockets de se lier au même port avec l’option
`SO_REUSEPORT`, et le noyau répartit les nouvelles connexions entre eux. Pas de primaire sur le chemin des données, et
la meilleure vitesse pour un serveur qui ouvre un très grand nombre de nouvelles connexions par seconde. Elle n’existe que
sous Linux, y équilibre bien, et pas ailleurs.

`server.strategy` vaut `auto`, qui choisit la valeur par défaut de la plateforme, ou le nom d’une stratégie. Quand la
stratégie choisie n’est pas prise en charge, le primaire se replie sur `round_robin`, qui fonctionne partout, et journalise
un avertissement avec la raison.

> [!NOTE] `reuseport` ne fonctionne pas encore
> Elle exige une version de la bibliothèque luv, que hecate utilise pour la boucle d’événements, qui expose l’option pour
> TCP. La version épinglée aujourd’hui ne le fait pas. `reactor.supports_reuseport()` le dit, et demander l’option lève une
> erreur qui la nomme, au lieu de l’ignorer. D’ici là, `auto` sélectionne `round_robin` sous Linux aussi. Le serveur reste
> complet, et aussi rapide pour les connexions réutilisées.

### Pourquoi ces deux-là

La conception repose sur une mesure sur les trois plateformes, avec quatre workers.

- **`reuseport`** a équilibré uniformément sous Linux. Sous macOS, un worker a pris toutes les connexions. Elle n’existe
  pas sous Windows. C’est le bon choix sous Linux et nulle part ailleurs.
- **Un socket d’écoute partagé par tous les workers** a mal équilibré sous Linux et macOS, et sous Windows un worker a pris
  toutes les connexions. Il n’équilibre nulle part, donc il n’est pas proposé.
- **Le primaire accepte et transfère chaque connexion** a équilibré parfaitement sur les trois plateformes, sans code
  natif. Pour les longues connexions, et jusqu’à environ 10 000 nouvelles connexions par seconde, il était aussi rapide que
  `reuseport`.

Le transfert a un coût dans le primaire : environ 37 microsecondes par nouvelle connexion. Cela place le plafond près de
27 000 nouvelles connexions par seconde sur la machine de test. Sous Windows, le transfert est plus lent, environ 3 300
par seconde. `round_robin` est donc la valeur par défaut là où `reuseport` n’équilibre pas, et le repli. `reuseport` n’a
d’importance que sous Linux, pour un serveur qui ouvre plus d’environ 10 000 nouvelles connexions par seconde. Un serveur
dont les clients réutilisent leurs connexions n’en est pas là.

## 5. Le tube de messages

Chaque worker a un **[tube de messages](../../reference/glossary.md#concurrency)** vers le primaire : une connexion entre
les deux processus qui transporte de courts messages sous forme de chaînes et, facultativement, un flux. Il est identique
sur toutes les plateformes, et ne transporte jamais vos requêtes. Voici les messages :

- `ready`, du worker : il est prêt à servir.
- `counters <requests> <connections>`, du worker : ses compteurs, au plus une fois par seconde et seulement quand une
  valeur a changé. Aujourd’hui `connections` compte les connexions que le worker a prises au primaire, et `requests` est
  inconnu (`-`), parce que le serveur HTTP ne tient pas encore de compteur de requêtes.
- `stop <seconds>`, du primaire : s’arrêter, avec la période de grâce en secondes.
- `connection`, avec un flux, du primaire (`round_robin`) : une connexion transférée.
- `received`, du worker (`round_robin`) : il a sorti le flux du message.

Les règles du protocole sont peu nombreuses. Un worker qui n’envoie pas `ready` dans les `ready_timeout` secondes (30 par
défaut) suivant son démarrage est tué et compté comme un plantage. Un worker qui voit le tube se fermer sait que le
primaire est mort : il se vide et se termine, de sorte qu’aucune protection spécifique à la plateforme contre les
orphelins n’est nécessaire. Et le primaire ne signale jamais directement un worker : il envoie `stop`, et tue le processus
une seconde après la période de grâce s’il s’exécute encore. Cela se comporte de la même façon sous Windows, où les
signaux POSIX n’existent pas.

Avec `round_robin`, le même tube transporte les connexions. Le primaire garde sa propre copie de chaque flux ouverte
jusqu’à ce que le worker réponde `received`. La raison est une propriété de macOS : un flux en transit dans un tube n’est
détenu par aucun processus, et macOS l’écarte quand un autre socket Unix se ferme, ce qui réinitialiserait une connexion
pendant un rechargement progressif. Les flux retenus pour un worker sont bornés par les connexions en transit vers lui.

## 6. Arrêt et rechargement

Un worker qui s’arrête ferme son écouteur et laisse finir les requêtes en cours pendant la
[période de grâce](../../reference/glossary.md#http). Puis il annule ce qui reste.

- Avec `round_robin`, le primaire cesse de transférer des connexions à un worker qui se vide, donc rien n’est perdu.
- Avec `reuseport`, le noyau réinitialise les connexions en attente dans la file (*backlog*) d’un socket qui se ferme. Un
  rechargement progressif démarre donc le remplaçant, attend son `ready`, puis arrête l’ancien, et garde au plus un worker
  hors service à la fois. Cette limite est documentée, pas cachée.

Le rechargement progressif remplace les workers par des processus neufs, un à la fois. La recette est dans
[Déploiement multiprocessus](multi-process-deployment.md#4-replace-the-workers-with-new-code). Les
workers héritent de tout l’environnement du primaire, plus quelques variables `HECATE_WORKER_*` qui portent leur rôle.
Un worker refuse une stratégie, un port, un hôte ou un `backlog` mal formé dans ces variables.

## 7. Ce qui existe aujourd’hui

Les primitives (`reactor.spawn`, `reactor.ipc`) et la politique (le superviseur, la stratégie `round_robin`, les clés
`server.workers` et `server.strategy`, l’arrêt en douceur, le rechargement progressif, les compteurs de connexions) sont
implémentées, et `hecate serve --workers N` démarre une application avec `N` workers. Trois choses manquent. La
stratégie `reuseport` est écrite et attend luv. Les compteurs de requêtes ne sont pas tenus. Et la suite de conformité des
stratégies sur les trois plateformes n’est pas écrite.

## 8. Limites et hors du périmètre

- Un worker ignore `SIGTERM` et `SIGINT`, parce qu’un terminal les envoie à tout le groupe de processus.
  `kill <worker pid>` ne fait rien : seul le primaire arrête un worker.
- Windows ne délivre jamais `SIGTERM` et ne surveille pas `SIGHUP`. Un gestionnaire de services qui arrête le primaire
  avec `TerminateProcess` n’obtient aucun arrêt en douceur : les workers voient le tube se fermer et se vident avec la
  période de grâce par défaut.
- Sous Linux, `SO_REUSEPORT` permet à tout processus du même utilisateur de se lier au même port et de prendre une part
  des connexions. Sur un hôte partagé, `round_robin` est le choix le plus sûr.

Hors de la conception : les fils pour servir les requêtes ; l’affinité de session (un worker ne peut pas transférer une
connexion vivante à un autre worker, donc les connexions WebSocket restent là où elles ont commencé) ; et les mises à jour
sans interruption du binaire par héritage de descripteurs à travers un nouvel exécutable.

## Pour aller plus loin

- [Déploiement multiprocessus](multi-process-deployment.md) : la question suivante. Comment démarrer les workers, les
  arrêter en douceur, les remplacer par du nouveau code et répondre à une sonde de santé ?
- [Lancer des processus et transmettre des connexions](../concurrency-and-processes/run-processes-and-pass-connections.md) :
  le mécanisme à la main, si vous voulez construire votre propre supervision.
- [Le modèle de transport](../down-to-the-network/transport-model.md) : sockets, flux et contre-pression en dessous.
- [Déléguer le travail lié au processeur](../concurrency-and-processes/offload-cpu-bound-work.md) : quand une requête est
  un calcul lourd, un worker pour elle plutôt qu’un worker pour le serveur.
- Référence : [`reactor.spawn`](../../reference/reactor/functions/spawn.md),
  [`reactor.ipc`](../../reference/reactor/ipc.md),
  [`reactor.supports_reuseport`](../../reference/reactor/functions/supports_reuseport.md),
  [`reactor.listen_tcp`](../../reference/reactor/functions/listen_tcp.md).
