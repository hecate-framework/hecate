---
description: Utiliser SQLite avec hecate.sqlite - ouvrir un fichier ou une base en mémoire depuis une URL, lier des paramètres, exécuter des transactions avec points de sauvegarde, borner un résultat, savoir quelle erreur est survenue, et comprendre ce qui s’exécute où (un thread par connexion, le réacteur ne bloque jamais).
order: 13
source_hash: 93240df6078d26ed
---

# Utiliser SQLite

*La bibliothèque a besoin d’une base de données qui tient dans un seul fichier, ou qui vit en mémoire pour les tests. Comment en ouvrir une, et qu’est-ce qui diffère d’une base avec serveur ?*

`hecate.sqlite` est le pilote de SQLite pour [`hecate.sql`](use-sql.md). Il implémente les mêmes interfaces
(`Driver`, `Connection`, `Statement`) au-dessus de la bibliothèque Rust `rusqlite`, qui compile SQLite dans un module
natif : les transactions, les paramètres et les classes d’erreurs de `hecate.sql` fonctionnent donc sans changement. Le
chargement d’extensions est exclu de la compilation, et un terme entre guillemets doubles est toujours un identifiant,
jamais une chaîne.

SQLite s’exécute dans votre processus, mais pas sur votre thread : chaque connexion a son propre thread, qui possède la
base et réveille le réacteur quand un résultat est prêt. Un appel suspend le calcul qui l’a fait et ne bloque pas le
réacteur longtemps : une longue requête n’arrête donc pas les autres requêtes. L’aller-retour entre threads coûte environ
40 microsecondes ; une lecture courte (un `SELECT`, `VALUES` ou `WITH` en lecture seule qui renvoie au plus 256 lignes)
s’exécute donc sur votre thread, bornée à environ un quart de milliseconde et sans jamais attendre un verrou ; si elle ne peut
pas se terminer dans ce délai, le thread de la connexion la rejoue. On obtient environ 140 000 requêtes ponctuelles par
seconde sur une connexion (13 000 quand chaque appel passe par le thread). Les écritures et `BEGIN`, `PRAGMA`, `ATTACH` passent
toujours par le thread. **Le réacteur est retenu environ 0,3 ms par lecture courte**, avec de rares arrêts d’environ 15 ms mesurés
après la libération d’un très gros résultat ; une lecture sur une base fichier peut aussi attendre le disque : ouvrez-la avec
`inline = false` pour envoyer chaque appel au thread de la connexion. Le module demande une chaîne d’outils Rust pour être
compilé (`lua tools/run.lua build-native sqlite`).

## Ouvrir une base

`sqlite.connect(cible)` prend une URL ou une table et renvoie une connexion (une valeur `<close>`) ; elle suspend
jusqu’à l’ouverture de la base, appelez-la donc dans le réacteur. `sqlite://:memory:` est une base en mémoire privée ;
`sqlite:///chemin/vers.db?readonly=true` est un fichier. Options : `busy_timeout` (5000 ms), `foreign_keys` (actif par
défaut), `journal_mode` (`wal` par défaut pour un fichier), `max_rows` (un appel qui renverrait plus de lignes échoue, la
connexion reste utilisable) et `statement_cache_size` (100 instructions préparées par connexion, 0 pour aucune) et `inline` (lectures courtes sur votre thread, vrai par défaut).

<!-- example: packages/sqlite/examples/hecate.sqlite.connect.lua -->
```lua
-- Open an in-memory database, create a table, insert with named
-- parameters and read the rows back. Opening suspends the computation,
-- not the reactor: the database lives on a thread of its own.
local reactor = require("hecate.reactor")
local sqlite = require("hecate.sqlite")

reactor.run(function()
  local connection <close> = sqlite.connect("sqlite://:memory:")
  connection:execute("CREATE TABLE books (id INTEGER PRIMARY KEY, title TEXT NOT NULL)")
  connection:execute("INSERT INTO books (title) VALUES (:title)", { title = "Dune" })
  local result = connection:query("SELECT id, title FROM books")
  for row in result:rows() do
    print(row.id, row.title)
  end
  -- Prints: 1	Dune
end)
```

Écrivez `?` ou `:nom` et passez les valeurs à part : elles ne deviennent jamais du SQL. Une chaîne en UTF-8 valide est
toujours liée comme texte (NUL compris) ; seule une chaîne qui n’est pas de l’UTF-8 valide est liée comme blob. `connection:prepare(texte)` donne un `Statement` que vous exécutez
plusieurs fois. `result:columns()` donne le `name` de chaque colonne et son `type` déclaré, tel qu’écrit dans le
`CREATE TABLE` (`VARCHAR(20)`, `DATETIME`) ; une expression ou un agrégat n’en a pas.

## Dates, décimaux et UUID

SQLite n’a pas de tels types. `sql.Date`, `sql.Timestamp` (décalage 0), `sql.Decimal` et `sql.Uuid` sont liés comme du texte,
et relus comme du texte, ou comme un nombre depuis une colonne `NUMERIC` ; l’[ORM](use-orm.md) les lit selon le type
déclaré. Un décimal de plus de 15 chiffres significatifs est refusé, car une colonne `NUMERIC` l’arrondirait ; liez une
chaîne pour le garder comme texte. Il n’y a pas de tableaux. Un booléen est stocké et
relu sous la forme 0 ou 1 ; l’ORM le lit comme un booléen quand l’attribut déclare `types.boolean`.

## Transactions et erreurs

Une transaction est validée quand sa fonction retourne et annulée quand elle lève une erreur ; une transaction imbriquée
est un point de sauvegarde. Seul le niveau d’isolation `serializable` existe, et `read_only` n’est pas pris en charge.
Une contrainte violée lève `IntegrityViolationError` (`context.kind` vaut `unique`, `foreign_key`, `not_null` ou
`check`), une base occupée ou verrouillée lève `SerializationFailureError` (rejouez la transaction), une instruction
invalide lève `SyntaxError`. Les messages nomment les tables et les colonnes, mais SQLite peut y citer un fragment de
l’instruction : n’écrivez aucun secret dans le texte d’une instruction. Quelques-uns citent aussi un paramètre que SQLite
n’a pas pu utiliser (`bad JSON path`, une expression de recherche plein texte, le fichier d’un `ATTACH`).

<!-- example: packages/sqlite/examples/hecate.sqlite.Connection.transaction.lua -->
```lua
-- A transaction commits when the function returns and rolls back
-- when it raises; a unique violation is an IntegrityViolationError.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local sqlite = require("hecate.sqlite")

reactor.run(function()
  local connection <close> = sqlite.connect("sqlite://:memory:")
  connection:execute("CREATE TABLE books (isbn TEXT PRIMARY KEY)")
  connection:transaction(function()
    connection:execute("INSERT INTO books VALUES (?)", { "978-0" })
  end)
  local ok, err = pcall(connection.execute, connection, "INSERT INTO books VALUES (?)", { "978-0" })
  ---@cast err any
  print(ok, core.is_instance_of(err, sql.IntegrityViolationError), err.context.kind)
  -- Prints: false	true	unique
end)
```

## Voir les instructions

Au niveau de gravité `debug`, le journal contient chaque instruction d’une connexion (`sql.query`), avec sa durée et jamais
ses paramètres. L’option `instrumentation` de `connect` reçoit un `sql.Instrumentation` de votre choix, par exemple pour
changer la seconde à partir de laquelle une instruction est signalée comme lente (`sql.slow_query`, avec son texte
seulement à la gravité `debug`), ou `false` pour n’en avoir aucun ; `logger` choisit où vont les enregistrements.

## Échéances et annulation

Un appel annulé, ou dont l’échéance expire (`reactor.deadline`), interrompt l’instruction en cours avec
`sqlite3_interrupt` au lieu de la laisser aller à son terme, puis ferme la connexion ; SQLite annule la transaction dont
l’instruction faisait partie. Fermer une connexion n’attend jamais.

La base peut donc être encore en cours de fermeture quand `close` rend la main. En mode `wal` (le mode par défaut pour un
fichier), rouvrir aussitôt le même fichier, après la fermeture de sa dernière connexion, peut lever `ConnectionError`
(`database is locked`) si `busy_timeout` est court. Gardez la valeur par défaut de 5000 ms, ou réessayez l’ouverture.

## Se fier au chemin

`path` est transmis tel quel à SQLite : les URI `file:` sont honorées, et `ATTACH DATABASE` ouvre ou crée tout fichier que le
processus peut écrire. N’en construisez aucun à partir d’une saisie utilisateur. `max_rows` compte des lignes, non des
octets, et n’est pas borné tant que vous ne le fixez pas.

## Pour aller plus loin

Le [pool](use-sql.md) fonctionne avec `sqlite.Driver()` comme avec tout pilote. Attention : une base en mémoire est
privée à sa connexion ; utilisez un fichier, ou une seule connexion, pour des tests qui partagent des données.
