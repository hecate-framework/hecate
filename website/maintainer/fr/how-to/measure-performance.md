---
description: Exécuter les benchmarks réseau (écho TCP, HTTP en texte brut, JSON à travers le noyau), lire leurs chiffres de latence et de débit, et comparer votre arbre de travail à une référence Git.
hecate: "0.x"
lua: "5.5"
order: 7
source_revision: 76389cebbaa19104cfd5ef494ef13ec4ba2138b8
---

# Mesurer les performances

Ce guide montre comment exécuter les benchmarks réseau du dépôt et comment comparer une modification à sa base. Il est
écrit pour hecate 0.x et Lua 5.5. Les benchmarks fonctionnent sous Linux et macOS.

Un scénario de benchmark démarre un serveur, puis le charge avec un générateur de charge écrit en Lua. Vous l’exécutez
avec `lua tools/run.lua bench <scenario>` depuis la racine du dépôt.

## Exécuter le scénario d’écho TCP

Le scénario `tcp-echo` mesure la couche de transport seule. Son serveur est un serveur d’écho construit sur
`hecate.reactor` et `hecate.net`.

Relevez la limite de fichiers ouverts au-dessus du nombre de connexions, puis lancez-le :

```sh
ulimit -n 20000
lua tools/run.lua bench tcp-echo --rounds=5 --connections=10000 --rate=5000 --duration=10
```

La tâche affiche, pour chaque mesure, la médiane, le minimum et le maximum sur l’ensemble des rondes, ainsi que le
rapport entre le plus grand et le plus petit. Ajoutez `--json` pour un rapport lisible par une machine.

| Mesure | Unité | Signification |
|---|---|---|
| `throughput` | requêtes/s | requêtes terminées par seconde après l’échauffement |
| `errors` | connexions | connexions qui n’ont pas pu s’ouvrir ou qui se sont rompues |
| `latency p50`, `p90`, `p99`, `p99.9`, `max` | µs | latence depuis l’instant dû |

Un débit inférieur à `--rate` signifie que le serveur, ou le générateur, est saturé.

### Options du générateur de charge

| Option | Signification |
|---|---|
| `--connections` | nombre de connexions |
| `--rate` | requêtes par seconde au total |
| `--duration` | secondes mesurées |
| `--warmup` | secondes avant le début de la mesure |
| `--payload` | octets de chaque requête |

### Pourquoi la latence se mesure depuis l’instant dû

Le générateur est à *boucle ouverte*. Chaque connexion doit envoyer une requête par intervalle, quoi que fasse le
serveur. La latence d’une requête se mesure depuis l’instant où elle était due, non depuis celui où elle a été envoyée.

Un serveur lent ne peut donc pas masquer sa file d’attente (omission coordonnée).

## Mesurer la pile HTTP et le noyau

Deux scénarios mesurent HTTP/1.1 avec le même genre de générateur à boucle ouverte. Leurs connexions sont des
[connexions persistantes](../../../../user/fr/reference/glossary/#http), gardées ouvertes pour plusieurs messages.

- `plaintext` : une action de `http.Server` répond à `GET /plaintext` par `Hello, World!`. Il mesure la pile HTTP
  seule.
- `kernel-json` : une `kernel.Application` à une seule route répond à `GET /json` par
  `{"message":"Hello, World!"}`. Le résultat est représenté avec le schéma de réponse déclaré et encodé en JSON.

La différence entre les deux est le coût du routage, de la répartition et de la sérialisation.

Les deux scénarios ont besoin des modules natifs de `json` et de `http`. Construisez-les une fois, puis exécutez les
scénarios :

```sh
lua tools/run.lua build-native json
lua tools/run.lua build-native http
lua tools/run.lua bench plaintext --rounds=5 --connections=100 --rate=5000 --duration=10
lua tools/run.lua bench kernel-json --rounds=5 --connections=100 --rate=5000 --duration=10
```

Deux options sont propres à ces scénarios :

- `--pipeline=N` écrit N requêtes d’un coup sur chaque connexion ([pipelining](../../../../user/fr/reference/glossary/#http)) ;
- `--path` change la cible de la requête.

La sortie ajoute la mesure `bad responses` : les connexions fermées parce qu’une réponse n’était pas un `200`.

Un seul processus serveur sature avant le générateur. Augmentez `--rate` jusqu’à ce que le débit ne le suive plus, puis
comparez les commits en dessous de ce point.

## Comparer à une base

`--compare` mesure votre arbre de travail par rapport à une référence Git :

```sh
lua tools/run.lua bench tcp-echo --compare=origin/main --rounds=7
```

La tâche extrait la référence dans `.hecate/bench-base`. Elle exécute les mêmes fichiers de scénario sur cet arbre et
sur votre arbre de travail, en alternance (A/B/A/B), sur le même hôte.

La tâche se termine avec le statut 1 quand une différence est à la fois :

- significative (test U de Mann-Whitney, p < 0,01) ;
- **et** supérieure à 10 % sur le débit ou la latence p99.

Tout écart plus petit est du bruit.

## Épingler les processus

Sur une machine à plusieurs cœurs, donnez au serveur et au générateur des cœurs distincts :

```sh
lua benchmarks/run.lua tcp-echo --server-pin=2 --load-pin=3
```

## Publier des chiffres

Les chiffres d’une machine partagée ou virtuelle servent à comparer deux commits, pas à être cités. Pour des chiffres
absolus, suivez la procédure pour un hôte au repos dans
[`benchmarks/README.md`](https://github.com/hecate-framework/hecate/blob/main/benchmarks/README.md).

Les demandes de fusion étiquetées `performance` exécutent la comparaison en CI (`benchmarks.yml`).
