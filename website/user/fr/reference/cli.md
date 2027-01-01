---
description: Les commandes de l’exécutable hecate - ce que fait chacune, ses options et ses codes de sortie.
order: 5
source_hash: f0a9369b7935c7a7
---

# La commande `hecate`

Cette page liste chaque commande de l’exécutable `hecate`, avec ses options. Lisez-la quand vous savez ce que vous voulez
faire (créer un projet, ajouter un rock, exporter le contrat, empaqueter une livraison) et que vous avez besoin de
l’écriture exacte de la commande, ou quand un script doit s’appuyer sur un statut de sortie. Pour apprendre les commandes
dans l’ordre où vous les rencontrez, lisez
[Les commandes de tous les jours](../guide/start/create-and-run-a-project.md). Pour livrer un projet, lisez
[Livrer sur un serveur](../guide/ship-it/deliver-to-a-server.md).

`hecate` est un exécutable unique qui embarque Lua 5.5, LuaRocks et ce dont la ligne de commande a besoin. C’est
l’interpréteur d’un projet Lua 5.5 : il exécute le code du projet dans un processus enfant, avec les modules du projet
sur le chemin de recherche, si bien qu’une machine n’a besoin ni de Lua ni de LuaRocks.

```mermaid
flowchart TD
    H["hecate"] --> P["Projets<br/>new, init, doctor,<br/>version, completion"]
    H --> D["Dépendances<br/>install, add, remove,<br/>outdated, update"]
    H --> R["Exécuter et tester<br/>serve, run, test"]
    H --> C["Contrat et documentation<br/>contract, doc, generate meta"]
    H --> L["Livraison<br/>package, generate systemd,<br/>generate workflow"]
```

## Conventions

- `hecate <command> --help` affiche les options d’une commande.
- Chaque commande accepte `--json` pour un résultat lisible par une machine.
- Un statut de sortie `0` signifie le succès, `1` un échec de la commande ou de ce qu’elle a exécuté, et `2` une erreur
  d’usage.

## Projets

Ces commandes créent un projet et vérifient la machine sur laquelle il s’exécute.

- **`hecate new <name> [--template api|minimal] [--ci github]`** crée le répertoire `<name>` à partir d’un modèle et
  refuse un répertoire qui existe.
  - `--ci github` écrit aussi `.github/workflows/ci.yml` (voir `hecate generate workflow`).
  - `api` (par défaut) est un contrôle de santé et une ressource avec ses schémas, son module de routes et ses tests.
  - `minimal` est le contrôle de santé seul.
  - Les deux écrivent le manifeste (avec la disposition `doc`), `main.lua`, `config/development.lua` et
    `config/test.lua`, les tests et une première page de documentation.
- **`hecate init [--name <name>]`** ajoute le modèle `minimal` au répertoire courant, en conservant chaque fichier qui
  existe.
- **`hecate doctor`** vérifie l’environnement : Lua, LuaRocks, libuv, les modules natifs, un compilateur C. Dans un
  projet, elle compare aussi la version de l’exécutable avec celle de `hecate.core` que le projet utilise, et avertit
  (sans échouer) lorsqu’elles diffèrent : exécutez `hecate install` ou mettez l’exécutable à jour.
- **`hecate version`** affiche les versions de hecate, de Lua, de LuaRocks et de libuv, ainsi que la plateforme.
- **`hecate completion bash|zsh|fish|powershell`** affiche le script de complétion d’un interpréteur de commandes.

## Dépendances

Les dépendances d’un projet sont des rocks, listés dans `hecate.project.lua` et verrouillés dans `hecate.lock`
(versionnez-le). `rocks_servers` dans le manifeste liste des serveurs LuaRocks supplémentaires, consultés avant
luarocks.org. `database_file` désigne le fichier (relatif au projet, non versionné) qui contient l’URL de connexion de
`hecate migrate`.

- **`hecate install [--frozen]`** installe les dépendances dans `lua_modules` et écrit `hecate.lock`.
  - Avec `--frozen`, elle installe exactement ce que dit le verrou. Elle échoue lorsque le manifeste et le verrou
    diffèrent, ou lorsqu’un fichier installé diffère de sa somme de contrôle enregistrée.
    La vérification a lieu après que LuaRocks a compilé les rocks (il compile en téléchargeant) : un rock qui ne
    correspond pas au verrou a déjà été compilé, et une compilation peut exécuter du code : supprimez `lua_modules` et
    examinez le serveur.
  - Les rocks avec du code C se compilent avec les en-têtes du Lua embarqué : aucun Lua du système n’est nécessaire.
- **`hecate add <rock>[@constraint] [--dev]`** ajoute une dépendance au manifeste, l’installe et met à jour le verrou.
  La contrainte vaut par défaut `~> major.minor` de la version installée. `--dev` ajoute le rock à
  `development_dependencies`.
- **`hecate remove <rock>`** retire une dépendance du manifeste et met à jour le verrou.
- **`hecate outdated`** liste les rocks qui ont une version plus récente et indique si la contrainte du manifeste
  l’autorise.
- **`hecate update [<rock>]`** prend les versions les plus récentes que les contraintes autorisent et réécrit le verrou.

## Exécuter et tester

- **`hecate serve [--watch] [--workers <n>] [--env <name>]`** exécute `main.lua` dans un processus enfant.
  - `--watch` le redémarre quand un fichier `.lua` de `src`, de `config` ou `main.lua` change.
  - `--workers` définit `HECATE_SERVER__WORKERS` (un nombre ou `auto`).
  - `--env` définit `HECATE_ENV`, par exemple `development`. Sans cette option, la variable est laissée telle quelle, et
    l’environnement est alors `production`.
  - Ctrl+C et `SIGTERM` arrêtent l’application proprement.
- **`hecate run <script> [--env <name>] [-- <arguments>]`** exécute un script du projet : un nom de `scripts` dans le
  manifeste, ou un fichier `.lua` à l’intérieur du projet. Les arguments qui lui sont destinés suivent `--`.
- **`hecate test [<path>...] [options]`** exécute les tests du projet (par défaut `tests/`) avec les dépendances du projet
  sur le chemin des modules. Elle fait tout ce dont une tâche d'intégration continue a besoin, sans rien installer d'autre :

  | Option | Effet |
  | --- | --- |
  | `--filter <motif>`, `--case <nom>`, `--tag <étiquette>`, `--exclude-tag <étiquette>` | sélectionnent les tests |
  | `--jobs <n>` | exécute les fichiers de test dans ce nombre de processus workers à la fois (par défaut : un processus, dans l'ordre) |
  | `--timeout <secondes>` | fait échouer un test qui dure plus longtemps |
  | `--leaks` | fait échouer un test qui laisse un handle libuv ouvert |
  | `--reporter <nom[:fichier]>` | `console`, `tap`, `junit` ou `json`, répétable ; un rapporteur avec fichier l'écrit, un seul écrit dans le terminal |
  | `--announce <none\|suite\|test>` | nomme chaque fichier ou test au moment où il démarre (sortie en texte brut) |
  | `--module-path <répertoire>`, `--native-path <répertoire>` | placent un répertoire de modules Lua ou natifs sur le chemin des modules, avant ceux du projet (répétable ; `*` remplace n'importe quel nom de répertoire) |
  | `--coverage <fichier>` | enregistre la couverture de lignes et écrit le rapport LCOV dans `<fichier>` |
  | `--coverage-include <motif>`, `--coverage-exclude <motif>` | n'enregistrent que les sources dont le chemin correspond au premier motif (par défaut `/src/`), et écartent celles qui correspondent au second |
  | `--coverage-source <répertoire>` | compte les fichiers Lua d'un répertoire même si aucun test ne les charge |
  | `--min-coverage <n>` ou `<motif>=<n>` | échoue quand la couverture, globale ou des fichiers qui correspondent au motif, est sous `n` pour cent |

  Les valeurs par défaut de toutes ces options se règlent dans la section `test` du manifeste (voir plus bas).

## Contrat et documentation

`--output` désigne toujours l’endroit où la commande écrit : un **fichier** pour toute commande qui écrit un seul fichier
(`contract export`, `generate`, `package`) et un **répertoire** pour `doc build`, qui écrit un site entier. `--help` le montre
(`--output=<file>` ou `--output=<dir>`).

- **`hecate contract export [--output <file>] [--pretty]`** écrit le document OpenAPI 3.1 de l’application. Le module
  nommé comme le projet doit avoir `application(options)` ; la section `contract` du manifeste donne le titre et la
  version.
- **`hecate contract lint <file>`** analyse un document OpenAPI. Elle sort avec `1` sur un constat d’erreur.
- **`hecate contract diff <old> <new>`** ou **`hecate contract diff <ref>`** liste les changements entre deux documents,
  ou entre l’`openapi.json` d’une référence git et l’application telle qu’elle est maintenant. La référence est lue avec
  `git show` ; `--file` nomme un autre fichier. Elle sort avec `1` sur une rupture de compatibilité.
- **`hecate doc build [--audience <name>] [--output <dir>] [--yes]`** construit le site de documentation du projet dans
  `docs/dist`. Quand le projet demande une référence de code, LuaLS exécute les greffons que sa configuration déclare ;
  la commande demande donc d’abord confirmation (`--yes` répond pour la CI). `--audience` est répétable et prend `user` ou
  `maintainer` ; toute autre valeur termine avec le code 2 avant le début de la construction. Avec `--json`, le résultat
  liste les `sites` construits.
- **`hecate generate meta [--namespace <name>] [--output <file>] [--force]`** écrit le fichier de déclarations LuaLS des
  schémas du contrat, `meta/<module>.schemas.lua` par défaut. Listez `meta` dans `workspace.library` de `.luarc.json`.
  `--force` écrase un fichier de sortie existant après avoir affiché le diff unifié du contenu existant et du nouveau
  (`unchanged`, et aucune réécriture, quand ils sont égaux ; avec `--json`, le diff est le champ `diff`).

## Migrations de base de données

Les commandes lisent le répertoire `migrations/` du projet (fichiers nommés `<horodatage>_<nom>.lua`) et exécutent le lanceur de
`hecate.migration` dans l’interpréteur du projet : le projet a donc besoin de `hecate install` et du rock de son pilote de base
(`hecate-postgresql`, `hecate-mysql` ou `hecate-sqlite`). L’URL de connexion vient, dans cet ordre, de `--database=<url>`
(elle l’emporte sur le reste, mais une option se voit dans la liste des processus), du fichier désigné par `database_file`
dans `hecate.project.lua` (un fichier Lua du projet qui retourne `{ url = "postgresql://user:secret@host/app" }`, non
versionné : ajoutez-le à `.gitignore`), puis de la variable `HECATE_DATABASE_URL`. Le schéma de l’URL
choisit le pilote : `postgresql` (ou `postgres`), `mysql` (ou `mariadb`), `sqlite`. `--directory=<chemin>` désigne un autre
répertoire de migrations.

- **`hecate migrate [--to=<id>]`** applique les migrations en attente dans l’ordre, aucune après `--to` s’il est donné.
  Tout autre mot après `migrate` est refusé (`unknown subcommand`).
- **`hecate migrate status`** liste chaque migration comme `applied`, `pending`, `changed` (le fichier a été modifié après son
  application) ou `missing` (appliquée, mais son fichier a disparu). Elle sort avec `1` quand l’une est `changed` ou `missing`.
- **`hecate migrate rollback [--steps=<n>]`** annule les dernières migrations appliquées, une par défaut, la plus récente
  d’abord. Elle affiche l’URL cible, mot de passe masqué, avant de s’exécuter, et le dit quand aucune migration n’est
  appliquée. Une migration sans `down` l’arrête avant que rien ne soit annulé. Elle ne demande aucune confirmation.
- **`hecate migrate new [<nom>]`** écrit `migrations/<horodatage UTC>_<nom>.lua` (`<horodatage UTC>.lua` sans nom) à partir d’un modèle dont `up` et `down` sont
  vides. Le nom emploie des minuscules, des chiffres et des tirets bas. Elle n’a pas besoin de base.

Le schéma de l’URL est vérifié avant toute exécution (sortie `2` s’il n’est aucun des quatre ci-dessus ; l’URL n’est jamais
affichée). Quand une migration échoue, la commande sort avec `1` et dit ce qui a été fait et pourquoi elle s’est arrêtée, par
exemple `applied 1, 2; 3 failed: ...`, avec une piste pour les raisons que nomme l’exécuteur : `checksum_mismatch` (écrire une
nouvelle migration plutôt que modifier une migration appliquée), `irreversible` (la migration nommée n’a pas de `down`) et
`unknown_target` (voir `hecate migrate status`). Une `cause` (une ligne de la sortie, une clé sous `--json`) désigne
l’erreur levée par la migration par sa classe et ses codes, ou par sa ligne dans le fichier, jamais par son message.
Sous `--json`, la réponse porte `ok: false`, `reason`, `message`, `id`,
`name` et les identifiants `applied` (ou `rolled_back`). Le mot de passe n’apparaît jamais dans un message. Quand le rock du
pilote n’est pas une dépendance du projet, l’erreur dit d’ajouter `hecate-<pilote>` aux dépendances du manifeste puis
d’exécuter `hecate install`. La variable `HECATE_DATABASE_URL` n’est lue que par la ligne de commande : ce n’est pas la clé de
configuration `database.url` de l’application.

## Livraison

- **`hecate package [--output <file>]`** écrit l’archive de livraison du projet et son `.sha256` : le manifeste, le
  verrou, `main.lua`, `src`, `config`, `lua_modules` et un fichier `RELEASE`. Exécutez d’abord `hecate install --frozen`,
  sur la plateforme du serveur. Les fichiers de `config` et de `src` dont le nom ressemble à un secret (`.env`, `*.pem`,
  `*.key`, `credentials*`...) et les liens symboliques restent hors de l’archive ; `lua_modules` part en entier, comme le
  verrou l’a vérifié. Voir [Livrer sur un serveur](../guide/ship-it/deliver-to-a-server.md).
- **`hecate generate systemd [--user <name>] [--workers <n>] [--working-directory <dir>] [--environment-file <file>] [--executable <path>] [--output <file>] [--force]`**
  affiche, ou écrit, l’unité systemd qui exécute `hecate serve` : elle s’arrête sur `SIGTERM` et recharge sur `SIGHUP`.
  - `--working-directory` et `--environment-file` sont des chemins sur le serveur (absolus) ; une valeur contenant un
    saut de ligne est refusée.
  - `--force` écrase un fichier de sortie existant après avoir affiché le diff unifié du contenu existant et du nouveau
    (`unchanged`, et aucune réécriture, quand ils sont égaux ; avec `--json`, le diff est le champ `diff`).
- **`hecate generate compose [dev|prod] [--output <file>] [--force]`** écrit l’exemple Docker Compose de la
  documentation, `dev` par défaut, dans `docker-compose.yml`, et rien de plus : il n’est pas adapté au projet. `dev`
  exécute l’application dans l’image de construction (le tag est la version de Hecate) avec le projet monté et un
  visualiseur Swagger UI ; `prod` exécute une image que vous construisez `FROM hecateframework/runtime`. Il conserve un fichier
  existant sauf avec `--force`, qui affiche d’abord le diff unifié (`unchanged`, rien de réécrit, quand ils sont
  égaux). Voir [Exécuter une application avec Docker Compose](../guide/ship-it/run-with-docker-compose.md).
- **`hecate generate workflow <ci|contract|docs-pages|release> [--provider github] [--doc] [--output <file>] [--force]`** écrit
  un workflow du projet, `.github/workflows/<kind>.yml` par défaut (`docs.yml` pour `docs-pages`). Il conserve un
  fichier existant sauf avec `--force`, qui affiche le diff unifié du fichier existant et du nouveau, puis écrase
  (contenu identique : `unchanged`, rien n’est réécrit ; avec `--json`, le diff est le champ `diff`). Les trois sortes :
  - `ci` s’exécute à chaque push et à chaque pull request, sous Linux, macOS et Windows : checkout, l’action
    d’installation de hecate (`hecate-framework/hecate-actions/setup`, `version` de la forme `X.Y.Z-R`, par exemple
    `0.4.0-1`, ou `0.4.2rc1-1` pour une préversion), `hecate install --frozen`, `hecate test`, puis
    `hecate contract export` et `hecate contract lint` quand le manifeste a une section `contract`, et
    `hecate doc build --yes` avec `--doc`.
  - `contract` (exige une section `contract`) s’exécute sur les pull requests avec tout l’historique et lance
    `hecate contract diff origin/<base branch>`, qui échoue sur une rupture de compatibilité : `openapi.json` doit être
    versionné sur la branche de base.
  - `docs-pages` s’exécute sur un push vers la branche par défaut, construit la documentation avec
    `hecate doc build --yes` et publie `docs/dist` sur GitHub Pages. Réglez la source de Pages sur « GitHub Actions » ;
    le site a des liens relatifs, il n’a donc besoin d’aucun chemin de base.

  - `release` s’exécute quand un tag est poussé : sous Linux, macOS et Windows, il lance `hecate install --frozen`,
    `hecate test` et `hecate package`, puis un dernier job crée une GitHub Release **en brouillon** contenant chaque
    archive et son `.sha256`, que vous relisez et publiez. C’est un brouillon : complétez-le pour votre propre livraison.

  Voir [Livrer sur un serveur](../guide/ship-it/deliver-to-a-server.md).

## Le manifeste

`hecate.project.lua` est un fichier Lua qui renvoie une table, lu sans aucune globale. Ses clés sont :

- `name`, `version`, `description`, `license` et `lua` ;
- `dependencies` et `development_dependencies` ;
- `scripts` et `rocks_servers` ;
- `contract`, avec `title`, `version` et `servers` ;
- `test`, les valeurs par défaut de `hecate test` : `paths`, `module_path` et `native_path` (répertoires ajoutés de modules Lua et de modules natifs ; un `*` remplace n'importe
  quel nom de répertoire, `packages/*/src`), `jobs`, `timeout`, `leaks`, `reporters`, `announce`, `stages` (une liste de
  `{ match, jobs }` : les fichiers dont le chemin correspond s'exécutent ensemble, `jobs` à la fois ; les fichiers qu'aucune
  étape ne décrit passent en dernier, un par un ; une `collection` sur un cas de test garde ses fichiers à l'écart les uns des autres, voir [Tester une application](../guide/start/test-an-application.md)) et `coverage` (`lcov`, `include`, `exclude`, `sources`, `minimum`, une liste
  de `{ percent, pattern }`) ; les options de la ligne de commande les remplacent ;
- `doc`, avec `guides_dir`, `output_dir`, `sources_dir`, `package_name` et `site_configuration_path`.

Voir [Les commandes de tous les jours](../guide/start/create-and-run-a-project.md) pour une visite.

## Pour aller plus loin

- [Créer votre premier projet](../guide/start/your-first-project.md) : ce que `hecate new` écrit et pourquoi, fichier par
  fichier.
- [Anatomie d’un projet](../guide/start/anatomy-of-a-project.md) : à quoi sert chaque fichier de la disposition du
  manifeste.
- [Servir et exporter le contrat](../guide/make-it-serious/serve-and-export-the-contract.md) : ce que `hecate contract`
  vous donne et comment éviter qu’il ne casse.
- [Déploiement multiprocessus](../guide/ship-it/multi-process-deployment.md) : ce que fait `--workers` à l’exécution.
