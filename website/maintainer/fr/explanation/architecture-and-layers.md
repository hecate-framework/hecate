---
description: Comment hecate est construit - des paquets en couches sans dépendance montante, du Lua d’abord et du code natif seulement là où il le faut, la vie d’une requête, et un démarrage qui valide tout avant de servir.
order: 6
source_hash: 91d2b95817d5a3eb
---

# Architecture et couches

*Comment hecate est-il divisé en paquets, et que se passe-t-il entre l’arrivée d’une requête et un démarrage qui échoue
tôt ?*

Cette page est la carte du projet pour qui s’apprête à le modifier. Elle commence par la plus petite unité, le paquet,
puis montre comment les paquets sont empilés en couches, où le code natif est permis, comment une requête traverse la
pile, et ce que le programme vérifie avant de servir quoi que ce soit. Lisez-la une fois avant la spécification du
domaine que vous allez toucher. Les spécifications sont plus précises, et cette page dit où les trouver.

```mermaid
flowchart TD
    A["1. Les paquets"] --> B["2. Les couches"]
    B --> C["3. Du Lua d’abord,<br/>du natif là où il le faut"]
    C --> D["4. La vie<br/>d’une requête"]
    D --> E["5. Le démarrage"]
```

## 1. Un framework, plusieurs paquets

hecate est un framework fait de paquets. Un *paquet* est un répertoire du dépôt, `packages/<name>/`. Il est publié sous
la forme d’un *rock* (un paquet LuaRocks), `hecate-<name>`, et il a une racine de module Lua, `hecate.<name>` : vous
écrivez `require "hecate.router"` pour utiliser le paquet `router`.

Le méta-module `hecate` réexporte ce dont une application typique a besoin (`Application`, `Controller`, `routes`,
`respond`, `problem`), de sorte que le code d’une application commence par un seul `require`. Il ne réexporte pas le
modèle objet : les classes se déclarent avec `core.class` de `hecate.core`, et les schémas se construisent avec
`hecate.schema`.

Tous les paquets partagent un seul modèle objet, une seule hiérarchie d’erreurs, un seul paquet de journalisation et une
seule configuration. Aucun paquet n’apporte un mécanisme parallèle qui lui soit propre : un contrôleur, un service et une
erreur sont tous des classes de `hecate.core`. Quand vous avez besoin d’un mécanisme qu’un autre paquet possède déjà,
vous le réutilisez.

**Pour en savoir plus.** [Le nommage, dans la vue d’ensemble de l’architecture](../architecture/overview.md) donne les
règles exactes de nommage, y compris la racine de module d’un paquet dont le nom contient un trait d’union
(`unicode-data` est `hecate.unicode_data`), et l’unique répertoire de `packages/` qui n’est pas un rock (`actions`).

## 2. Les couches

Les paquets sont rangés en couches, de la fondation vers le haut. Un paquet ne dépend que de paquets d’une couche
inférieure ou de sa propre couche, et jamais en cycle. Le dépôt le vérifie : `lua tools/run.lua check-boundaries`
refuse une dépendance montante, et la CI l’exécute.

```mermaid
flowchart TD
    M["Méta<br/>hecate"] --> F["Framework<br/>kernel, config, container,<br/>openapi"]
    T["Outillage<br/>test, doc, cli"] --> F
    D["Données<br/>query, sql, orm, pilotes"] --> R
    F --> P["Protocole<br/>http, router, schema"]
    P --> R["Exécution<br/>reactor, net, json, log"]
    R --> O["Fondation<br/>core, unicode"]
```

Une flèche se lit « peut dépendre de ». L’image est simplifiée (les paquets d’outillage et de données ne dépendent que de
ce dont ils ont besoin, `doc` par exemple d’aucun paquet du framework) : les arêtes exactes sont dans le graphe de la
[vue d’ensemble de l’architecture](../architecture/overview.md), qui est généré à partir des rockspecs par
`gen-dependency-graph`.

Les couches, du bas vers le haut :

- **Couche 0, Fondation** : `core` (le modèle objet, les erreurs, les énumérations), et `unicode` avec `unicode-data`
  (la normalisation des chaînes UTF-8). Ils ne font aucune entrée-sortie et n’utilisent aucun réacteur, afin que tout
  autre paquet puisse s’en servir ([ADR 0032](../adr/0032-unicode-normalisation-packages.md)).
- **Couche 1, Exécution** : `reactor` (le [réacteur](../../../../user/fr/reference/glossary/#concurrency) et son
  planificateur, les minuteurs, les processus et le système de fichiers), `net` (flux, TCP, UDP, tubes, résolution de
  noms, TLS), `json` et `log` (la journalisation structurée).
- **Couche 2, Protocole** : `http` (le serveur et le client HTTP/1.1), `router`, `schema` et, prévu, `websocket`.
- **Couche 3, Framework** : `config`, `container` (le
  [conteneur](../../../../user/fr/reference/glossary/#object-model-and-architecture)), `kernel` (l’application),
  `openapi` et, prévus, `security` et `template`.
- **Données** : `query`, `sql`, les pilotes de bases de données (`postgresql`, `mysql`, `sqlite`), `redis`, `orm` et
  `migration` sont écrits ; `mongodb` et `sqlserver` sont prévus.
- **Outillage** : `test`, `doc` et `cli`.
- **Méta** : `hecate`, les réexportations de la surface du framework.

Un autre répertoire de `packages/` est hors des couches : `actions` contient les GitHub Actions du projet et n’est pas un
rock Lua.

Tous les paquets n’existent pas encore. Les phases 0 à 3 de la [feuille de route](../roadmap.md) ont livré tous les
paquets jusqu’à `cli`, `test`, `doc`, `openapi` et `hecate`. Les paquets de données (`sql`, `query`, `postgresql`,
`mysql`, `sqlite`, `redis`, `migration`, `orm`) ont été livrés par la phase 4. `websocket`, `security`, `template`, `mongodb` et
`sqlserver` sont la phase 5. Le README de chaque paquet s’ouvre sur son statut, et
[le catalogue](https://github.com/hecate-framework/hecate/blob/main/packages/README.md) les liste tous.

Pourquoi des couches ? Elles gardent chaque paquet utilisable seul. `router` ne dépend que de `core` : il compile une
table de routes et met des chemins en correspondance, et ne sait rien des connexions HTTP. `http` sert des requêtes et ne
sait rien des routes. `kernel`, dans la couche framework, les réunit. Vous pouvez utiliser `hecate.http` sans le noyau,
ou `hecate.schema` dans un programme qui n’est pas un serveur. Quand vous ajoutez une dépendance, les couches vous disent
si elle est permise. Si elle ne l’est pas, c’est la conception qui est fausse, pas la vérification : descendez le code,
ou inversez la dépendance.

## 3. Du Lua d’abord, du code natif là où il le faut

hecate est écrit en Lua. Le code natif n’est utilisé que là où Lua ne peut pas atteindre la performance ou l’accès au
système nécessaires :

- les entrées-sorties asynchrones utilisent libuv, par la liaison luv ;
- l’analyse de HTTP/1.1 utilise llhttp ;
- JSON utilise le décodeur yyjson (C) et l’encodeur serde_json (Rust) ;
- TLS utilise rustls ;
- le générateur de documentation utilise comrak et syntect, dans un module Rust ;
- l’exécutable `hecate` est un hôte en C qui embarque Lua 5.5, LuaRocks et les modules natifs ;
- les pilotes de bases de données lient des bibliothèques Rust reconnues, chacun dans un module natif à lui :
  `tokio-postgres` pour PostgreSQL, `sqlx` pour MySQL et MariaDB, `rusqlite` (avec SQLite embarqué) pour SQLite
  ([ADR 0037](../adr/0037-database-drivers-bind-rust-libraries.md), [ADR 0038](../adr/0038-sqlite-binds-rusqlite.md)) ;
- `luasodium` est la dépendance décidée pour la cryptographie ([ADR 0030](../adr/0030-luasodium-for-cryptography.md)) ;
  aucun paquet n’en dépend encore.

Seul `reactor` charge luv. Les autres paquets atteignent le système d’exploitation par lui. Les pilotes de bases de
données sont l’exception : leur bibliothèque fait ses entrées-sorties sur ses propres threads, et le module réveille le
réacteur, de sorte qu’un appelant est suspendu comme pour toute autre entrée-sortie. Le client Redis est écrit en Lua
au-dessus de `hecate.net`, comme le seront les pilotes MongoDB et SQL Server : ils coopèrent alors avec le réacteur et
n’ont besoin d’aucune compilation par plateforme.

Chaque composant natif a une décision derrière lui, et un nouveau exige un ADR. Le code C est du C11, compilé avec les
avertissements traités comme des erreurs et testé sous AddressSanitizer et UndefinedBehaviorSanitizer sous Linux.
`lua tools/run.lua build-native <package>` compile un module natif, et vous en avez besoin avant d’exécuter quoi que ce
soit qui décode du JSON ou sert du HTTP.

**Pour en savoir plus.** [La politique du code natif](../architecture/overview.md#native-code-policy) liste les
composants avec leurs décisions, y compris celles qui restent à prendre.

## 4. La vie d’une requête

Une requête va du réacteur au serveur, aux filtres, au routeur, à la validation et à l’action, puis revient.

```mermaid
sequenceDiagram
    participant R as reactor
    participant H as http.Server
    participant K as kernel
    participant F as filtres
    participant A as action
    R->>H: connexion lisible
    H->>K: requête analysée, nouvelle coroutine
    K->>F: filtres globaux
    F->>F: route trouvée, filtres du module et de la route
    F->>K: entrées converties et validées
    K->>A: l’action s’exécute
    A-->>K: valeur ou problème
    K-->>H: réponse
    H-->>R: écrite
```

Trois faits que l’image ne peut pas dire :

- Chaque requête s’exécute dans sa propre coroutine, à l’intérieur d’une portée (la région de concurrence structurée).
  Ce que la requête démarre avec `fork` est annulé quand la requête se termine ou est abandonnée.
- Les filtres globaux enveloppent l’étape de routage : les réponses `404`, `405`, `400` et `OPTIONS` automatique passent
  donc par eux. Les filtres d’un module fonctionnel ne s’appliquent qu’aux routes de ce module.
- Les entrées sont validées après tous les filtres, juste avant l’action. Une requête qui échoue à la validation
  n’atteint jamais l’action, et passe quand même par les filtres sur le chemin du retour, sous la forme d’une réponse de
  problème `422`.

**Pour en savoir plus.** Le site utilisateur décrit le même chemin pas à pas, du point de vue de la personne qui écrit
l’action : [La vie d’une requête](../../../../user/fr/guide/discover/life-of-a-request/). La spécification est
[HTTP et routage](../architecture/http-and-routing.md) ; les règles de concurrence sont dans
[concurrence](../architecture/concurrency.md).

## 5. Un démarrage qui valide tout

La [configuration](../../../../user/fr/reference/glossary/#configuration) est chargée en premier, par
`hecate.load_configuration` : elle fusionne ses couches et valide le résultat par rapport à son schéma, ou lève une
erreur. `Application:boot()`, que `serve()` appelle, fait ensuite le reste du travail qui peut échouer avant la première
requête.

```mermaid
flowchart TD
    C["Configuration<br/>chargée et validée"] --> M["1. Ordonner les<br/>modules fonctionnels"]
    M --> S["2. Lier les services,<br/>valider le conteneur"]
    S --> T["3. Collecter les routes<br/>dans une table de routes"]
    T --> D["4. Construire le<br/>répartiteur"]
    D --> L["Écouter"]
```

Les quatre étapes de `boot` :

1. Ordonner les modules fonctionnels après les modules qu’ils exigent ; refuser un doublon, un cycle ou un module
   manquant.
2. Lier les services et valider le graphe du conteneur : liaisons manquantes et cycles.
3. Collecter les contrôleurs et les modules de routes dans une seule table de routes, et vérifier que chaque action est
   une méthode de son contrôleur.
4. Construire le répartiteur : compiler le routeur, résoudre les schémas de chaque route, vérifier les noms de liaison
   que les contrôleurs déclarent comme dépendances, et composer la chaîne de filtres de chaque route.

Les schémas et les déclarations de routes sont déjà vérifiés quand ils sont déclarés, au chargement des modules qui les
contiennent.

Tout échec arrête le démarrage avec une erreur précise. Rien n’est vérifié pour la première fois à la première requête :
une faute de frappe dans un nom de liaison ou dans un paramètre de chemin fait échouer le programme quand vous le
démarrez, pas quand un client la découvre. Un démarrage qui échoue ne modifie pas non plus de réglage qui vaudrait pour tout le
processus. Quand vous ajoutez une vérification au framework, mettez-la ici, et donnez-lui une erreur qui nomme ce qui
est faux.

Avec plusieurs workers, le [primaire](../../../../user/fr/reference/glossary/#concurrency) démarre l’application une
fois avant de lancer le moindre worker, si bien qu’une telle erreur est signalée une seule fois. Voir
[Service multiprocessus](../../../../user/fr/guide/ship-it/multi-process-serving/).

**Pour en savoir plus.** [La séquence de démarrage de la vue d’ensemble](../architecture/overview.md#boot-sequence)
ajoute la dernière étape, le lancement des workers et l’écoute, et dit quel paquet fait quoi aujourd’hui.

## Pour aller plus loin

- [Mesurer la performance](../how-to/measure-performance.md) : que faire quand un changement touche un chemin critique,
  et comment un résultat est comparé à sa base.
- [Les spécifications d’architecture](../architecture/index.md) : les règles précises de chaque domaine, un document par
  domaine.
- [Les enregistrements de décision](../adr/index.md) : pourquoi chaque choix a été fait, et lesquels vous contraignent.
- [Le modèle objet](../../../../user/fr/guide/down-to-the-network/object-model/) : classes, traits et interfaces, le
  mécanisme partagé sur lequel tous les paquets reposent.
- [Le modèle de concurrence](../../../../user/fr/guide/concurrency-and-processes/concurrency-model/) : réacteur,
  coroutines et portées, dans lesquels s’exécute chaque requête.
- [Le modèle HTTP](../../../../user/fr/guide/down-to-the-network/http-model/) : ce que sont une requête et une réponse,
  telles que le serveur les voit.
