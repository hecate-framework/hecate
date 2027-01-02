---
description: Changer le schéma d’une base en toute sécurité avec hecate.migration - écrire des fichiers de migration réversibles, les appliquer dans l’ordre, les annuler, et être prévenu quand un fichier appliqué a été modifié.
order: 16
source_hash: 0087704d9fcb7552
---

# Migrer le schéma

*La table de la bibliothèque change chaque semaine. Comment changer le schéma de la même façon sur chaque machine, et annuler un changement qui a mal tourné ?*

`hecate.migration` garde le schéma dans des fichiers versionnés. Une migration est une classe qui étend `hecate.migration.Migration`, écrite dans un fichier Lua nommé `<id>_<nom>.lua`
qui la retourne. La classe redéfinit `up` (le changement) et, quand le changement peut être annulé, `down`. Le lanceur retient ce qu’il a
appliqué dans une relation de la base elle-même, `hecate_migrations`, avec le SHA-256 de chaque fichier
(les fins de ligne sont lues comme `\n` : une copie de travail sous Windows donne la même empreinte).

## Écrire une migration

`from_source(file_name, source)` évalue le texte d’un fichier, vérifie qu’il retourne une classe qui étend `Migration`, et
l’instancie. L’identifiant est la partie du nom de fichier avant le premier tiret bas : il ordonne les migrations, un
horodatage convient donc bien. `up` et `down` reçoivent un contexte dont `execute` accepte du texte ou un arbre
d’expressions de `hecate.query`, si bien qu’un même fichier peut servir tous les dialectes. Une classe qui ne redéfinit pas
`up` est refusée (`invalid_migration`) ; celle qui ne redéfinit pas `down` n’est pas réversible (`is_reversible()`), et son
annulation s’arrête avec `irreversible`. Une migration étant une classe, un projet peut écrire sa propre classe de base, qui
étend `Migration`, pour partager des aides.

<!-- example: packages/migration/examples/hecate.migration.from_source.lua -->
```lua
-- A migration is a class that extends `Migration`; its file returns the
-- class. The checksum is the SHA-256 of the text, so an edited file is
-- detected once it was applied.
local migration = require("hecate.migration")

local file = migration.from_source("20261220000001_create_books.lua", [[
local core = require("hecate.core")
local migration = require("hecate.migration")

local CreateBooks = core.class("CreateBooks", migration.Migration)

function CreateBooks:up(context) context:execute("CREATE TABLE books (id INTEGER)") end
function CreateBooks:down(context) context:execute("DROP TABLE books") end

return core.finalise(CreateBooks)
]])
print(file.id, file.name)
-- Prints: 20261220000001	create_books
print(#file.checksum, file:is_reversible())
-- Prints: 64	true
```

`query.definition` propose `add_constraint` et `drop_constraint`, dans `alter_relation`, pour PostgreSQL, MySQL, MariaDB et
SQL Server. SQLite ne sait ni ajouter ni supprimer les contraintes d’une relation existante, et une migration qui le demande
est refusée : recréez la relation avec les contraintes voulues, copiez les tuples, supprimez l’ancienne relation et renommez
la nouvelle. `drop_constraint` prend le nom que connaît la base : MySQL et MariaDB nomment toute clé primaire `PRIMARY`.

## Appliquer et annuler

Un `Migrator` prend une connexion et les migrations. `status()` liste ce qui est appliqué et ce qui est en attente,
`apply{ to? }` exécute les migrations en attente dans l’ordre, aucune après `to`, et retourne leurs identifiants,
`rollback{ steps? }` annule les migrations appliquées aux identifiants les plus élevés, avec leur `down`. Chaque migration s’exécute dans une transaction avec son enregistrement, quand le dialecte a
du DDL transactionnel (PostgreSQL, SQLite et SQL Server en ont ; MySQL et MariaDB non, et le lanceur s’exécute alors sans
transaction).

<!-- example: packages/migration/examples/hecate.migration.Migrator.lua -->
```lua
-- A migrator applies the pending migrations in order, each in a
-- transaction with its record, and rolls the last ones back.
-- The fake driver stands in for a real one: it records what it is sent.
local sql = require("hecate.sql")
local migration = require("hecate.migration")

local driver = sql.FakeDriver({ dialect = "postgresql" })
driver:respond('SELECT "hecate_migrations"', sql.ResultSet({
  columns = { { name = "id" }, { name = "name" }, { name = "checksum" }, { name = "applied_at" } },
  rows = {},
}))
local connection = driver:connect("fake://")

local migrator = migration.Migrator({
  connection = connection,
  migrations = {
    migration.from_source("1_create_books.lua", [[
local core = require("hecate.core")
local migration = require("hecate.migration")

local CreateBooks = core.class("CreateBooks", migration.Migration)

function CreateBooks:up(context) context:execute("CREATE TABLE books (id INTEGER)") end
function CreateBooks:down(context) context:execute("DROP TABLE books") end

return core.finalise(CreateBooks)
]]),
  },
})

print(table.concat(migrator:apply(), ","))
-- Prints: 1
```

## Ce que le lanceur refuse, et ce dont il avertit seulement

Le lanceur s’arrête avec une `MigrationError` dont `context.reason` dit pourquoi, au lieu de deviner :

- `checksum_mismatch`: un fichier appliqué a été modifié. Écrivez plutôt une nouvelle migration.
- `missing_migration`: une migration appliquée n’a plus de fichier.
- `irreversible`: une annulation a atteint une migration sans `down`.
- `failed`: une migration a levé une erreur. Là où le dialecte n’a pas de DDL transactionnel (MySQL, MariaDB), ce qui s’est exécuté avant l’échec reste dans la base et la migration n’est pas enregistrée : `context.applied_statements` liste les instructions déjà appliquées.

### Se remettre d’un échec sur MySQL ou MariaDB

Les instructions exécutées avant l’échec sont les premières de la migration ; `hecate migrate` en donne le nombre, et
`hecate migrate --json` les liste dans `applied_statements`. Relancer la migration telle quelle échouerait sur ce qui existe
déjà, donc :

1. Annulez à la main ce que ces instructions ont fait (supprimez la relation ou l’attribut qu’elles ont créé, par exemple).
2. Corrigez la cause de l’échec dans le fichier de migration.
3. Relancez `hecate migrate`.

Après l’échec d’une annulation, la migration reste enregistrée comme appliquée : refaites à la main ce que les instructions
de `down` avaient défait, corrigez `down`, puis annulez à nouveau.

La lecture du répertoire `migrations/` et les commandes `hecate migrate` relèvent de la ligne de commande (`hecate.cli`),
pas de ce paquet : `hecate.migration` s’exécute sur la connexion qu’on lui donne. Depuis un projet, `hecate migrate new [<nom>]`
crée un fichier, `hecate migrate` applique les migrations en attente, `hecate migrate status` montre où en est chacune et
`hecate migrate rollback` annule la dernière ; elles sont listées dans
[La commande `hecate`](../../reference/cli.md#migrations-de-base-de-données). Quand une migration échoue, la commande sort avec `1` et dit ce
qu’elle a appliqué et pourquoi elle s’est arrêtée, par exemple `applied 1, 2; 3 failed: ...`, avec la piste qui convient à la
`reason` ci-dessus. Une ligne `cause:` désigne l’erreur levée par la migration par sa classe et ses codes
(`hecate.sql.SyntaxError (SQLSTATE 42601)`), ou par sa ligne dans le fichier ; son message est omis, car une base peut y citer
une valeur. `hecate migrate rollback` ne demande aucune confirmation : elle affiche la base visée, mot de passe masqué,
puis s’exécute.

Une migration en attente plus ancienne qu’une migration déjà appliquée arrive quand deux développeurs ajoutent des migrations en
parallèle. Elle est appliquée, dans l’ordre, et le lanceur journalise un avertissement (option `logger`, par défaut
`log.default()`) : la refuser casserait l’environnement du second développeur pour une migration qui s’exécute très bien.

Rien ne verrouille la base entre deux exécutions : appliquez les migrations depuis un seul endroit, une fois par
déploiement, et non depuis chaque instance de l’application à son démarrage.
