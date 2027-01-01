---
description: Exécuter les benchmarks réseau (écho TCP, HTTP en texte brut, JSON par le noyau) et les micro-benchmarks des paquets, lire leurs chiffres de latence et de débit, et comparer votre arbre de travail à une référence Git.
order: 7
source_hash: c98578fc59c6b62e
---

# Mesurer la performance

*J’ai changé quelque chose sur un chemin critique. Est-ce que cela a ralenti hecate, et comment le montrer ?*

La performance est une exigence de hecate, pas un bonus. Cette page montre comment la mesurer sur votre machine avec les
benchmarks du dépôt, comment lire les chiffres, et comment comparer votre arbre de travail à sa base afin qu’une
régression soit repérée avec des preuves et non avec une impression. Les benchmarks s’exécutent sous Linux et macOS ;
Windows est une plateforme de développement, pas une cible de benchmark.

## Comment fonctionne un benchmark

Un *scénario* est un répertoire de `benchmarks/scenarios/<name>/` avec deux fichiers Lua : `server.lua` démarre
l’application testée et affiche `listening <port>`, et `load.lua` la pilote et affiche une ligne `label value unit` par
mesure. La tâche `bench` démarre le serveur, exécute le générateur de charge pendant un certain nombre de *tours*, et
rapporte la médiane et la dispersion de chaque mesure.

```mermaid
flowchart TD
    T["lua tools/run.lua<br/>bench SCENARIO"] --> S["server.lua<br/>l’application testée"]
    T --> L["load.lua<br/>le générateur de charge"]
    L -- "requêtes" --> S
    S -- "réponses" --> L
    L --> R["mesures<br/>par tour"]
    R --> M["médiane, min, max<br/>sur les tours"]
```

Le générateur de charge est écrit en Lua sur le réacteur du dépôt, aucun outil tiers n’est donc nécessaire. Vous
exécutez tout depuis la racine du dépôt.

## 1. Exécuter le scénario d’écho TCP

Le scénario `tcp-echo` mesure la couche de transport seule. Son serveur est un serveur d’écho construit sur
`hecate.reactor` et `hecate.net`. C’est le scénario le plus simple : commencez par lui pour vérifier que votre machine et
la tâche fonctionnent.

Relevez la limite de fichiers ouverts au-dessus du nombre de connexions, puis exécutez-le :

```sh
ulimit -n 20000
lua tools/run.lua bench tcp-echo --rounds=5 --connections=10000 --rate=5000 --duration=10
```

La tâche affiche, pour chaque mesure, la médiane, le minimum et le maximum sur les tours, et le rapport entre le plus
grand et le plus petit. Voici la sortie d’une courte exécution sur une machine virtuelle partagée (100 connexions,
1 000 requêtes par seconde, 3 tours). Vos chiffres différeront ; regardez la forme.

```text
# tcp-echo, 3 rounds
measure                    median          min          max  max/min
throughput                 1000.0        999.0       1000.0     1.00  requests/s
errors                        0.0          0.0          0.0     0.00  connections
latency p50                 644.1        641.1        699.2     1.09  us
latency p90                1179.7       1122.2       1227.3     1.09  us
latency p99                3634.1       3294.7       4705.8     1.43  us
latency p99.9              7762.0       7158.3       8640.7     1.21  us
latency max               10302.3       9271.9      10597.2     1.14  us
```

Ce qu’il faut remarquer : le débit est égal au rythme demandé et il n’y a aucune erreur : le serveur a donc suivi. La
latence croît de la médiane vers la queue de distribution : le p99.9 vaut douze fois le p50, ce qui est normal, et c’est
la queue qu’un changement dégrade d’ordinaire en premier. La colonne `max/min` est le bruit de la mesure : une colonne
très au-dessus de 1 signifie que la machine n’était pas au calme.

Ajoutez `--json` pour un rapport lisible par une machine.

### Les mesures

- `throughput` (requêtes par seconde) compte les requêtes terminées par seconde après l’échauffement.
- `errors` (connexions) compte les connexions qui n’ont pas pu s’ouvrir ou qui se sont rompues.
- `latency p50`, `p90`, `p99`, `p99.9` et `max` (microsecondes) donnent la latence, mesurée à partir de l’heure prévue.

Un débit inférieur à `--rate` signifie que le serveur, ou le générateur, est saturé.

### Les options du générateur de charge

- `--connections` est le nombre de connexions.
- `--rate` est le nombre total de requêtes par seconde.
- `--duration` est le nombre de secondes mesurées.
- `--warmup` est le nombre de secondes avant le début de la mesure.
- `--payload` est la taille en octets de chaque requête.

### Pourquoi la latence est mesurée à partir de l’heure prévue

Le générateur est en *boucle ouverte*. Chaque connexion doit envoyer une requête par intervalle, quoi que fasse le
serveur. La latence d’une requête est mesurée à partir de l’instant où elle était prévue, pas de l’instant où elle a été
envoyée.

Un serveur lent ne peut donc pas cacher sa file d’attente. Un générateur qui attend une réponse avant d’envoyer la
requête suivante enverrait moins de requêtes précisément quand le serveur est lent, et les chiffres auraient l’air bons :
cette erreur s’appelle l’omission coordonnée (*coordinated omission*).

## 2. Mesurer la pile HTTP et le noyau

Deux scénarios mesurent HTTP/1.1 avec le même genre de générateur en boucle ouverte. Leurs connexions sont des
[connexions persistantes](../../../../user/fr/reference/glossary/#http), gardées ouvertes pour plusieurs messages.

- `plaintext` : une action de `http.Server` répond à `GET /plaintext` par `Hello, World!`. Il mesure la pile HTTP seule.
- `kernel-json` : une `kernel.Application` avec une route répond à `GET /json` par `{"message":"Hello, World!"}`. Le
  résultat est représenté avec le schéma de réponse déclaré et encodé en JSON.

La différence entre les deux est le coût du routage, de la répartition et de la sérialisation. Si votre changement est
dans le routeur, les filtres, les schémas ou l’encodage, `kernel-json` est le scénario qui le voit.

Les deux scénarios ont besoin des modules natifs de `json` et de `http`. Compilez-les une fois, puis exécutez les
scénarios :

```sh
lua tools/run.lua build-native json
lua tools/run.lua build-native http
lua tools/run.lua bench plaintext --rounds=5 --connections=100 --rate=5000 --duration=10
lua tools/run.lua bench kernel-json --rounds=5 --connections=100 --rate=5000 --duration=10
```

Deux options sont propres à ces scénarios :

- `--pipeline=N` écrit N requêtes d’un coup sur chaque connexion
  ([pipelining](../../../../user/fr/reference/glossary/#http)) ;
- `--path` change la cible de la requête.

La sortie ajoute la mesure `bad responses` : les connexions fermées parce qu’une réponse n’était pas un `200`.

Un processus serveur sature avant le générateur. Augmentez `--rate` jusqu’à ce que le débit cesse de le suivre, puis
comparez les commits en dessous de ce point.

Un troisième scénario, `accept-spread`, mesure le service multiprocessus : les connexions par seconde et la régularité
avec laquelle les workers se les partagent, par stratégie d’écoute. Ses options et sa lecture sont dans
`benchmarks/README.md`.

### Les scénarios de base de données

Trois scénarios placent `hecate.postgresql`, `sql.Pool` et l’ORM derrière le noyau, sur une table de 10 000 lignes que le
serveur crée :

- `db-single` : `GET /db` lit une ligne par sa clé ;
- `db-multiple` : `GET /queries?queries=20` lit 20 lignes ;
- `db-updates` : `GET /updates?queries=20` lit 20 lignes, les modifie et les écrit en une transaction.

Ils ont besoin d’un serveur PostgreSQL, désigné par `HECATE_POSTGRESQL_URL`, et des modules natifs de `json`, `http` et
`postgresql`. Sans eux, un scénario se déclare ignoré.

```sh
export HECATE_POSTGRESQL_URL='postgresql://postgres:secret@127.0.0.1:5432/postgres?sslmode=disable'
lua tools/run.lua build-native postgresql
lua tools/run.lua bench db-single --rate=500
lua tools/run.lua bench db-updates --server-args=driver --rate=40
```

`--server-args=driver` exécute les mêmes instructions sans l’ORM : la différence entre les deux est le coût de l’ORM.
Un processus sature sur son processeur à un faible débit ; choisissez donc `--rate` sous ce point pour comparer les
latences. Les chiffres mesurés et leur comparaison avec un client Go sont dans les
[benchmarks de la phase 4](https://github.com/hecate-framework/hecate/blob/main/docs/reviews/phase-4-benchmarks.md).

## 3. Comparer à une base

Un chiffre seul dit peu de chose. `--compare` mesure votre arbre de travail par rapport à une référence Git :

```sh
lua tools/run.lua bench tcp-echo --compare=origin/main --rounds=7
```

La tâche extrait la référence dans `.hecate/bench-base`. Elle exécute les mêmes fichiers de scénario sur cet arbre et sur
votre arbre de travail, en alternance (A/B/A/B), sur la même machine. L’alternance répartit la dérive de la machine
(température, une tâche en arrière-plan) sur les deux côtés au lieu de la faire peser sur un seul.

```mermaid
flowchart TD
    B["base<br/>origin/main"] --> A1["tour 1 : A"]
    H["modifié<br/>votre arbre"] --> B1["tour 1 : B"]
    A1 --> B1
    B1 --> A2["tour 2 : A"]
    A2 --> B2["tour 2 : B"]
    B2 --> V["Test U de Mann-Whitney<br/>et seuil de 10 %"]
```

La tâche sort avec le statut 1 quand une différence est à la fois :

- significative (test U de Mann-Whitney, p < 0,01) ;
- **et** supérieure à 10 % sur le débit ou sur la latence p99.

Tout ce qui est plus petit est du bruit. L’arbre de base utilise les modules natifs compilés dans votre arbre de
travail : un changement du code natif (`json`, `http`) n’est pas comparé, mesurez-le donc à la main, en compilant chaque
arbre à tour de rôle.

## 4. Épingler les processus

Sur une machine à plusieurs cœurs, donnez au serveur et au générateur des cœurs distincts :

```sh
lua benchmarks/run.lua tcp-echo --server-pin=2 --load-pin=3
```

## 5. Exécuter les micro-benchmarks d’un paquet

Chaque paquet garde ses micro-benchmarks dans `packages/<package>/benchmarks/<name>.lua` : le codec JSON, la mise en
correspondance du routeur, les validateurs de schémas, l’ordonnanceur, le journal, l’analyseur HTTP. La même tâche
`bench` les liste et les exécute :

```sh
lua tools/run.lua bench --list                      # tous les benchmarks et scénarios
lua tools/run.lua bench router/match --runs=5       # un benchmark, cinq tours
lua tools/run.lua bench json --pin=2,3 --yes        # un paquet entier, sur les CPU 2 et 3
```

Un tour exécute une fois chaque benchmark choisi, pour que la dérive de la machine soit répartie sur tous. La tâche
avertit quand l’hôte n’est pas calme et écrit un `summary.md` avec le minimum, la médiane, le maximum et le `max/min` de
chaque mesure dans `benchmarks/results/<host>-<date>/`. Un benchmark est un fichier Lua qui imprime des lignes de la
forme `<label> <value> <unit>`.

## 6. Publier des chiffres

Les chiffres d’une machine partagée ou virtuelle sont bons pour comparer deux commits, pas pour être cités. Pour des
chiffres absolus, suivez la procédure pour une machine au calme dans
[`benchmarks/README.md`](https://github.com/hecate-framework/hecate/blob/main/benchmarks/README.md) : une machine au
calme, une fréquence d’horloge fixe, des processus épinglés, au moins trois exécutions, et une description de la machine.

Les pull requests étiquetées `performance` exécutent la comparaison dans la CI (`benchmarks.yml`).

## Pour aller plus loin

- [Architecture et couches](../explanation/architecture-and-layers.md) : ce que les scénarios traversent, du réacteur au
  noyau, et pourquoi chaque couche peut être mesurée seule.
- [Spécifications d’architecture](../architecture/index.md) : la spécification du chemin critique que vous avez changé.
- [La feuille de route](../roadmap.md) : les benchmarks restant à écrire (validation, routage).
- [`benchmarks/README.md`](https://github.com/hecate-framework/hecate/blob/main/benchmarks/README.md) : la procédure
  complète pour des chiffres absolus, par plateforme.
