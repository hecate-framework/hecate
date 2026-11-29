---
description: Comment hecate est construit - des paquets en couches sans dépendance montante, du Lua d’abord et du code natif seulement quand il le faut, la vie d’une requête, et un démarrage qui valide tout avant de servir.
hecate: "0.x"
lua: "5.5"
order: 6
source_revision: 2d1454139f302f0187359e251e0eada379cc6e0f
---

# Architecture et couches

Cette page explique comment hecate est divisé en paquets et pourquoi, comment une requête les traverse, et ce qui se
passe au démarrage. Elle est écrite pour hecate 0.x et Lua 5.5.

## Un framework, de nombreux paquets {#one-framework-many-packages}

hecate est un framework fait de paquets. Chaque paquet est un rock, `hecate-<name>`, avec une racine de module Lua,
`hecate.<name>` (`require "hecate.router"`). Le méta-module `hecate` réexporte ce dont une application typique a
besoin (`Application`, `Controller`, `routes`, `respond`, `problem`), pour que le code de l’application commence par un
seul `require`. Il ne réexporte pas le modèle objet : les classes se déclarent avec `core.class` de `hecate.core`, et
les schémas se construisent avec `hecate.schema`.

Tous les paquets partagent un modèle objet, une hiérarchie d’erreurs, un paquet de journalisation et une
configuration. Aucun paquet n’apporte de mécanisme parallèle qui lui soit propre : un contrôleur, un service et une
erreur sont tous des classes de `hecate.core`.

## Couches {#layers}

Les paquets sont rangés en couches. Un paquet ne dépend que de paquets d’une couche inférieure ou de sa propre couche,
et jamais en cycle. Une vérification du dépôt refuse une dépendance montante.

| Couche | Paquets | Rôle |
|---|---|---|
| 0 Fondation | `core` | modèle objet, erreurs, énumérations |
| 1 Exécution | `reactor`, `net`, `json`, `log` | le [réacteur](../../../../user/fr/reference/glossary/#concurrency) et son transport, flux et TLS, JSON, journalisation structurée |
| 2 Protocole | `http`, `router`, `schema`, `websocket` | serveur et client HTTP/1.1, routage, schémas |
| 3 Framework | `config`, `container`, `kernel`, `openapi`, `security`, `template` | configuration, [conteneur](../../../../user/fr/reference/glossary/#object-model-and-architecture), l’application, contrats |
| Données | `query`, `sql`, les pilotes de bases de données, `orm`, `migration`, `redis`, `mongodb` | accès aux données |
| Outillage | `test`, `doc`, `cli` | tests, documentation, ligne de commande |
| Méta | `hecate` | réexportations de la surface du framework |

Tous les paquets n’existent pas encore. `websocket`, `openapi`, `security`, `template`, les paquets de données et les
paquets d’outillage (sauf une première partie de `doc`) sont spécifiés et prévus pour des phases ultérieures.

Les couches rendent chaque paquet utilisable seul. `router` ne dépend que de `core` : il compile une table de routes et
apparie des chemins, et ne sait rien des connexions HTTP. `http` sert des requêtes et ne sait rien des routes.
`kernel`, dans la couche framework, les réunit. Vous pouvez utiliser `hecate.http` sans le noyau, ou `hecate.schema`
dans un programme qui n’est pas un serveur.

## Du Lua d’abord {#lua-first}

hecate est écrit en Lua. Le code natif n’est utilisé que là où Lua ne peut pas atteindre les performances ou l’accès au
système nécessaires :

| Besoin | Composant natif |
|---|---|
| E/S asynchrones | libuv, par la liaison luv |
| analyse de HTTP/1.1 | llhttp |
| JSON | le décodeur yyjson (C) et l’encodeur serde_json (Rust) |
| TLS | rustls |

Seul `reactor` charge luv. Les autres paquets atteignent le système d’exploitation par lui : ils n’ont donc besoin
d’aucun code natif propre. Les protocoles de bases de données sont prévus en Lua au-dessus de `hecate.net`, pour la même
raison : ils coopèrent alors avec le réacteur et n’exigent aucune construction par plateforme.

## La vie d’une requête {#the-life-of-a-request}

Une requête va du réacteur aux filtres, au routeur, à la validation et à l’action, puis revient. Le site des
utilisateurs la décrit pas à pas dans
[La vie d’une requête](../../../../user/fr/explanation/life-of-a-request/).

## Un démarrage qui valide tout {#a-boot-that-validates-everything}

La [configuration](../../../../user/fr/reference/glossary/#configuration) est chargée en premier, par
`hecate.load_configuration` : elle fusionne ses couches et valide le résultat par rapport à son schéma, ou lève une
erreur. `Application:boot()`, que `serve()` appelle, fait ensuite le reste du travail qui peut échouer avant la première
requête :

1. Ordonner les modules fonctionnels après les modules qu’ils exigent ; refuser un doublon, un cycle ou un module
   manquant.
2. Lier les services et valider le graphe du conteneur : liaisons manquantes et cycles.
3. Rassembler les contrôleurs et les modules de routes en une seule table de routes, et vérifier que chaque action est
   une méthode de son contrôleur.
4. Construire le répartiteur : compiler le routeur, résoudre les schémas de chaque route, vérifier les noms de liaison
   que les contrôleurs déclarent comme dépendances, et composer la chaîne de filtres de chaque route.

Les schémas et les déclarations de routes sont déjà vérifiés quand ils sont déclarés, au chargement des modules qui les
contiennent.

Tout échec arrête le démarrage avec une erreur précise. Rien n’est vérifié pour la première fois à la première
requête : une faute de frappe dans un nom de liaison ou un paramètre de chemin échoue au lancement du programme, non
quand un client la découvre. Un démarrage échoué ne change non plus aucun réglage à l’échelle du processus.

Avec plusieurs workers, le [primaire](../../../../user/fr/reference/glossary/#concurrency) démarre l’application une
fois avant de démarrer un worker : une telle erreur est donc signalée une fois. Voir
[Le service multi-processus](../../../../user/fr/explanation/multi-process-serving/).

## Voir aussi {#see-also}

- [Le modèle objet](../../../../user/fr/explanation/object-model/)
- [Le modèle de concurrence](../../../../user/fr/explanation/concurrency-model/)
- [Le modèle HTTP](../../../../user/fr/explanation/http-model/)
