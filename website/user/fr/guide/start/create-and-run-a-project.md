---
title: Commandes de tous les jours
description: Les commandes que vous utilisez tous les jours sur un projet hecate - tester, servir avec un observateur, exporter et comparer le contrat, construire la documentation et tenir les dépendances à jour.
order: 5
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Les commandes que vous utilisez tous les jours

*Quelles commandes `hecate` taper pendant que je travaille sur un projet, et que fait chacune ?*

Vous avez déjà lancé `hecate new`, `install`, `test`, `serve` et `contract export` dans [Créer votre premier projet](your-first-project.md).
Cette page est le reste de la boîte à outils, avec les options que vous voudrez, groupées selon le moment où vous les
utilisez. Chaque commande affiche ses propres options avec `hecate <command> --help`, et la liste complète est dans la
[référence de la commande](../../reference/cli.md). Une commande se termine par `0` en cas de succès, par `1` quand
elle-même ou ce qu’elle a lancé a échoué, et par `2` quand vous l’avez mal utilisée.

```mermaid
flowchart TD
    W["écrire du code"] --> T["hecate test"]
    T --> S["hecate serve --watch"]
    S --> K["hecate contract diff"]
    K --> C["commit"]
    C --> W
```

La boucle d’une journée de travail : vous écrivez, vous testez, vous lancez et vous regardez, vous vérifiez qu’aucun
client n’est cassé, vous commitez. Les sections ci-dessous suivent cette boucle.

## Pendant que vous écrivez : tester et servir

```sh
hecate test
hecate test --filter "unknown_book"
hecate test --jobs 4
```

`hecate test` exécute les fichiers de `tests/`. `--filter` garde les tests dont le nom complet correspond à un motif
Lua, ce qui est pratique pendant que vous corrigez un test. `--jobs 4` exécute les fichiers de test dans quatre
processus worker à la fois, ce qui devient utile quand la suite grandit. Deux autres options sélectionnent des tests par
cas (`--case`) ou par étiquette (`--tag`, `--exclude-tag`). La commande se termine par `1` si un test échoue : elle peut
donc conditionner un commit ou un job de CI.

```sh
hecate serve --env development --watch
```

`hecate serve` exécute `main.lua`. `--watch` redémarre l’application quand un fichier `.lua` de `src/`, de `config/` ou
`main.lua` change : vous enregistrez et vous appelez de nouveau. `--env development` choisit l’environnement, donc quel
fichier de `config/` est lu. La valeur par défaut est `production`, qui démarre un processus worker par cœur moins un ;
`--workers 2` choisit le nombre. Le port vient de la variable `PORT` (8080 par défaut), par exemple
`PORT=9000 hecate serve --env development`. Ctrl+C arrête l’application en douceur : elle termine d’abord les requêtes
en cours.

> [!NOTE] En savoir plus : environnements et workers
> Plusieurs workers sont plusieurs processus de la même application, qui partagent un port, de sorte qu’un serveur
> occupé utilise tous ses cœurs. [Configurer une application](../make-it-serious/configure-an-application.md) explique
> les environnements, et [Déploiement multi-processus](../ship-it/multi-process-deployment.md) explique comment les
> workers se partagent les connexions.

## Avant de commiter : le contrat

```sh
hecate contract export --output openapi.json
hecate contract lint openapi.json
hecate contract diff main
```

`export` écrit le [contrat](../make-it-serious/serve-and-export-the-contract.md) OpenAPI 3.1 de l’application : la
section `contract` du manifeste donne son titre et sa version. `lint` vérifie le document par rapport aux règles d’un
bon contrat et se termine par `1` quand il trouve une erreur. `diff main` compare l’`openapi.json` commité sur la
référence git `main` avec l’application telle qu’elle est maintenant, liste ce qui a changé, et se termine par `1`
quand le changement casserait un client existant : une route retirée, une nouvelle propriété requise dans une requête,
une borne plus stricte. Lancez-le avant d’ouvrir une pull request.

```sh
hecate generate meta
```

`generate meta` écrit `meta/bookshelf.schemas.lua`, un fichier de déclarations qui fait connaître à votre éditeur les
types des schémas du contrat. Listez le dossier `meta` dans `workspace.library` du `.luarc.json` de votre éditeur.

## Quand vous documentez : le site

```sh
hecate doc build --yes
```

Le site va dans `docs/dist` : un dossier de fichiers statiques, construit à partir des pages Markdown de `docs/` et de
la référence de code de `src/`. Les fichiers n’ont pas besoin de serveur : ouvrez `docs/dist/maintainer/index.html`
depuis le système de fichiers, ou publiez le dossier sur n’importe quel hébergeur statique. La référence de code lance
LuaLS, qui lance les plugins que sa configuration déclare : ne construisez qu’un projet de confiance, et répondez à la
question (ou passez `--yes`) en connaissance de cause.

## Quand une bibliothèque change : les dépendances

```sh
hecate install
hecate add plc@"~> 0.5"
hecate outdated
hecate update
```

`install` met les bibliothèques du manifeste dans `lua_modules/` et écrit `hecate.lock`. Commitez le verrou, et
utilisez `hecate install --frozen` en CI et sur les serveurs : il installe exactement ce que dit le verrou, et échoue
quand le manifeste et le verrou divergent ou quand un fichier installé ne correspond pas à sa somme de contrôle
enregistrée. `add` et `remove` modifient le manifeste et le verrou ; `outdated` liste les bibliothèques qui ont une
version plus récente et si vos contraintes l’autorisent ; `update` prend les versions les plus récentes qu’elles
autorisent.

## Quand quelque chose semble anormal

```sh
hecate version
hecate doctor
```

`version` affiche les versions de hecate, de Lua, de LuaRocks et de libuv, et la plateforme. `doctor` vérifie
l’environnement : Lua, LuaRocks, libuv, les modules natifs et un compilateur C. Dans un projet, il compare aussi la
version de l’exécutable avec le `hecate.core` que le projet utilise, et avertit quand elles diffèrent : lancez
`hecate install`, ou mettez l’exécutable à jour.

## Aller plus loin

- [Tester une application](test-an-application.md) : l’étape suivante de la boucle, écrire des tests qui démarrent
  l’application et l’appellent.
- [Valider l’entrée avec des schémas](../make-it-serious/validate-with-schemas.md) : la première chose dont une vraie
  application a besoin au-delà du projet généré.
- [Servir et exporter le contrat](../make-it-serious/serve-and-export-the-contract.md) : servir le document OpenAPI
  depuis l’application elle-même, et les règles du lint.
- [Livrer sur un serveur](../ship-it/deliver-to-a-server.md) : `hecate package`, l’unité systemd et les workflows de CI,
  quand vous êtes prêt à mettre le projet sur une machine.
