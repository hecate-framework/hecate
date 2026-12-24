---
description: Utiliser SQLite avec hecate.sqlite - ouvrir un fichier ou une base en mémoire depuis une URL, lier des paramètres, exécuter des transactions avec points de sauvegarde, savoir quelle erreur est survenue, et comprendre que les appels bloquent jusqu’à l’arrivée de l’exécution sur le pool de threads.
order: 13
source_hash: b1a9c28d66b41f50
---

# Utiliser SQLite

*La bibliothèque a besoin d’une base de données qui tient dans un seul fichier, ou qui vit en mémoire pour les tests. Comment en ouvrir une, et qu’est-ce qui diffère d’une base avec serveur ?*

`hecate.sqlite` est le pilote de SQLite pour [`hecate.sql`](use-sql.md). Il implémente les mêmes interfaces
(`Driver`, `Connection`, `Statement`) au-dessus d’une liaison C vers l’amalgame SQLite embarqué : les transactions, les
paramètres et les classes d’erreurs de `hecate.sql` fonctionnent donc sans changement. Le chargement d’extensions est
exclu de la compilation.

> **État.** Les appels sont synchrones pour l’instant : un appel bloque le fil appelant jusqu’au retour de SQLite.
> L’exécution sur le pool de threads de libuv attend [OQ-182](../../../../../docs/open-questions.md) ; l’API ne changera pas.

## Ouvrir une base

`sqlite.connect(cible)` prend une URL ou une table et renvoie une connexion (une valeur `<close>`). `sqlite://:memory:`
est une base en mémoire privée ; `sqlite:///chemin/vers.db?readonly=true` est un fichier. Options : `busy_timeout`
(5000 ms), `foreign_keys` (actif par défaut) et `journal_mode` (`wal` par défaut pour un fichier).

<!-- example: packages/sqlite/examples/hecate.sqlite.connect.lua -->
```lua
-- Open an in-memory database, create a table, insert with named
-- parameters and read the rows back.
local sqlite = require("hecate.sqlite")

local connection <close> = sqlite.connect("sqlite://:memory:")
connection:execute("CREATE TABLE books (id INTEGER PRIMARY KEY, title TEXT NOT NULL)")
connection:execute("INSERT INTO books (title) VALUES (:title)", { title = "Dune" })
local result = connection:query("SELECT id, title FROM books")
for row in result:rows() do
  print(row.id, row.title)
end
-- Prints: 1	Dune
```

Écrivez `$1` ou `:nom` et passez les valeurs à part : elles ne deviennent jamais du SQL. `connection:prepare(texte)`
donne un `Statement` que vous exécutez plusieurs fois.

## Transactions et erreurs

Une transaction est validée quand sa fonction retourne et annulée quand elle lève une erreur ; une transaction imbriquée
est un point de sauvegarde. Seul le niveau d’isolation `serializable` existe, et `read_only` n’est pas pris en charge.
Une contrainte violée lève `IntegrityViolationError` (`context.kind` vaut `unique`, `foreign_key`, `not_null` ou
`check`), une base occupée ou verrouillée lève `SerializationFailureError` (rejouez la transaction), une instruction
invalide lève `SyntaxError`.

<!-- example: packages/sqlite/examples/hecate.sqlite.Connection.transaction.lua -->
```lua
-- A transaction commits when the function returns and rolls back
-- when it raises; a unique violation is an IntegrityViolationError.
local core = require("hecate.core")
local sql = require("hecate.sql")
local sqlite = require("hecate.sqlite")

local connection <close> = sqlite.connect("sqlite://:memory:")
connection:execute("CREATE TABLE books (isbn TEXT PRIMARY KEY)")
connection:transaction(function()
  connection:execute("INSERT INTO books VALUES ($1)", { "978-0" })
end)
local ok, err = pcall(connection.execute, connection, "INSERT INTO books VALUES ($1)", { "978-0" })
---@cast err any
print(ok, core.is_instance_of(err, sql.IntegrityViolationError), err.context.kind)
-- Prints: false	true	unique
```

## Pour aller plus loin

Le [pool](use-sql.md) fonctionne avec `sqlite.Driver()` comme avec tout pilote. Attention : une base en mémoire est
privée à sa connexion ; utilisez un fichier, ou une seule connexion, pour des tests qui partagent des données.
