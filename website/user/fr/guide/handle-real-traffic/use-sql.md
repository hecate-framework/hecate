---
description: Parler à une base SQL avec hecate.sql - se connecter depuis une URL, partager un pool entre les requêtes, exécuter une transaction avec points de sauvegarde, passer les paramètres sans risque, savoir quelle erreur est survenue, et tester sans laisser de lignes derrière soi.
order: 11
source_hash: e3ce8b5563486acc
---

# Utiliser SQL

*La bibliothèque doit garder ses livres dans une base de données. Comment lui parler sans lier mon code à un seul produit, et qu’est-ce qui empêche un changement à moitié fait d’atteindre les données ?*

`hecate.sql` est la couche entre votre code et un **pilote** de base de données (`hecate.postgresql`, `hecate.sqlite`,
`hecate.mysql`). Elle définit ce que tout pilote offre (connexion, instruction, transaction, ensemble de résultats), et
ajoute ce qu’aucun pilote ne devrait réécrire : un pool, des transactions avec points de sauvegarde, une seule hiérarchie
d’erreurs, une seule syntaxe de paramètres et de l’instrumentation. Votre code dépend de `hecate.sql` ; le pilote est
choisi par l’URL. Chaque appel *suspend* la coroutine en cours pendant qu’il attend.

## Nommer la base avec une URL

Une URL de connexion nomme le pilote, le serveur et la base. `redact_url` masque le mot de passe, pour que l’URL puisse
être journalisée.
Encodez en pourcentage `/`, `?`, `#` et `@` dans un mot de passe : `parse_url` refuse une URL où l’un d’eux est laissé tel
quel.

<!-- example: packages/sql/examples/hecate.sql.parse_url.lua -->
```lua
-- A connection URL names the driver;
-- `redact_url` hides the password so the URL can be logged.
local sql = require("hecate.sql")

local url = "postgresql://app:s3cret@db.example.org:5433/bookshelf"
print(sql.parse_url(url).host)
-- Prints: db.example.org
print(sql.redact_url(url))
-- Prints: postgresql://app:***@db.example.org:5433/bookshelf
```

## Passer des paramètres, ne jamais construire du texte

Écrivez `?` (par position, comme dans `query.raw`) ou `:title` (par nom) dans une instruction, et donnez les valeurs à
part. On emploie un seul style par instruction, jamais les deux. Pour répéter une valeur avec `?`, passez-la une fois par
`?` ; `??` est un `?` littéral (écrivez `??|` pour l'opérateur JSONB `?|` de PostgreSQL). Le pilote traduit les paramètres vers son propre style et envoie les valeurs
séparément du texte : une valeur ne peut donc jamais devenir du SQL. Le `NULL` de SQL est `sql.NULL`, car le `nil` de Lua ne
peut pas figurer dans une liste.

## Partager les connexions avec un pool

Une connexion sert une tâche à la fois. Un `sql.Pool` prête des connexions et les reprend : `pool:with(function(connection)
... end)` en acquiert une, exécute la fonction, et rend la connexion quoi qu’il arrive. Si aucune connexion n’est libre avant
l’échéance d’acquisition, l’appel échoue avec `PoolTimeoutError` au lieu d’attendre indéfiniment. Le pool vérifie la santé
d’une connexion avant de la prêter, la retire après sa durée de vie maximale ou son temps d’inactivité, réinitialise sa
session au retour, et écarte celle qui a échoué pour une autre raison qu’une erreur de base (un appel annulé a pu laisser une
réponse non lue). Le pool ne garde l’URL dans aucun de ses champs : un pool journalisé ne montre pas le mot de
passe. `pool:stats()` compte les connexions libres, prêtées et en attente.

## Exécuter une transaction

`sql.transaction(connection, fn)` envoie `BEGIN`, exécute `fn`, puis `COMMIT` si elle retourne et `ROLLBACK` si elle lève une
erreur (qui est relevée ensuite). Une transaction dans une autre est un **point de sauvegarde** : son échec n’annule que sa
propre part. Les options donnent le niveau d’isolation (`read committed`, `repeatable read`, `serializable`) et `read_only`,
sur la transaction la plus externe.
L’annulation est envoyée même si la tâche est en cours d’annulation (elle dispose de 5 secondes), et un `COMMIT` qui échoue
est suivi d’un `ROLLBACK` : la connexion ne reste pas dans la transaction. `tx:commit()` et `tx:rollback()` décident
seulement de la fin : l’instruction part quand `fn` retourne, et une `fn` qui lève une erreur annule même après
`tx:commit()`.

<!-- example: packages/sql/examples/hecate.sql.transaction.lua -->
```lua
-- A transaction commits when the function returns and rolls back
-- when it fails; a nested one is a savepoint.
-- The fake driver stands in for a real one: it records what it is sent.
local sql = require("hecate.sql")

local connection = sql.FakeDriver():connect("fake://")

sql.transaction(connection, function(tx)
  connection:execute("INSERT INTO books (title) VALUES (?)", { "Dune" })
  local ok = pcall(sql.transaction, connection, function()
    connection:execute("INSERT INTO books (title) VALUES (?)", { "Dune" })
    error("duplicate title", 0)
  end)
  print(ok)
  -- Prints: false
end)

local sent = {}
for _, statement in ipairs(connection.statements) do sent[#sent + 1] = statement.text end
print(table.concat(sent, "\n"))
-- Prints: BEGIN
-- INSERT INTO books (title) VALUES (?)
-- SAVEPOINT hecate_sp_2
-- INSERT INTO books (title) VALUES (?)
-- ROLLBACK TO SAVEPOINT hecate_sp_2
-- RELEASE SAVEPOINT hecate_sp_2
-- COMMIT
```

La profondeur est gardée par connexion : deux tâches ne doivent donc pas partager une connexion à l’intérieur d’une
transaction, et le pool ne la prête qu’à une seule à la fois.

## Savoir quelle erreur est survenue

Tout échec est une `DatabaseError`, et le code SQLSTATE du serveur choisit la sous-classe : `IntegrityViolationError`
(unicité, clé étrangère, non nul), `SerializationFailureError` et `DeadlockDetectedError` (rejouer la transaction),
`SyntaxError`, `ConnectionError`, `PoolTimeoutError`, `TransactionError`. Attrapez la classe sur laquelle vous pouvez agir
et laissez remonter les autres. Les messages que Hecate écrit ne contiennent jamais la valeur d’un paramètre ; celui d’un
serveur de base de données peut en citer une (un nom qu’il ne connaît pas, par exemple) : traitez-le comme un texte non
sûr.

## Observer ce qui s’exécute

`sql.Instrumentation` enregistre chaque instruction comme un événement de débogage, avertit quand l’une dépasse un seuil,
tient des compteurs, et appelle un point d’accroche que vous lui donnez. Elle journalise le texte d’une instruction et sa
durée, **jamais les paramètres**.

Les connexions de PostgreSQL, MySQL, MariaDB et SQLite en ont déjà une : réglez la gravité sur `debug` pour voir chaque
instruction dans le journal, requêtes de l’ORM comprises. Une instruction qui prend une seconde ou
plus est aussi signalée par un avertissement (`sql.slow_query`), avec son texte seulement quand la gravité est `debug`.
Donnez à l’option `instrumentation` de `connect` la vôtre pour un autre seuil, ou `false` pour n’en avoir aucune. Les instructions d’un
pipeline PostgreSQL ne sont pas mesurées. Comme le texte est
journalisé, passez les valeurs en paramètres et n’écrivez pas de secret dans une instruction.

## Tester sans laisser de lignes

`sql.fixture.transactional(case, { connect = ... })` ouvre une transaction avant chaque test et l’annule après lui : un test
voit une base propre et la laisse propre ; le code testé utilise des points de sauvegarde. Quand des processus de test
s’exécutent en parallèle sur une même base, `worker_schema` donne à chacun son propre nom de schéma
(`create_worker_schema` le crée, avec les instructions de PostgreSQL). `sql.FakeDriver` répond des
résultats scénarisés et enregistre chaque instruction et ses paramètres, pour les tests qui n’ont pas besoin de serveur ;
`sql.conformance.add` est la suite que tout pilote doit réussir.

## Traduire une requête pour chaque dialecte

Une requête construite avec `hecate.query` ne connaît aucune base. `connection:execute(arbre)` demande au pilote quel
dialecte il parle (et quelle version du serveur), traduit l’arbre, puis envoie le texte et les paramètres séparément. On
peut aussi traduire à la main avec `sql.dialect.translate(descripteur, arbre)`. Chaque nom est délimité comme le veut le
dialecte, avec le caractère de délimitation doublé ; les valeurs ne sont jamais écrites dans le texte ; les constantes
d’une définition de table sont échappées.

<!-- example: packages/sql/examples/hecate.sql.translate.lua -->
```lua
-- One query tree, one text per dialect: names are quoted, values stay out
-- of the text as parameters, and what a server lacks is refused.
local query = require("hecate.query")
local sql = require("hecate.sql")

local books = query.relation("books")
local find = query.from(books):selection(books.title:equals("Dune")):projection(books.id)

local function translate(dialect, tree)
  return sql.dialect.translate({ dialect = dialect }, tree)[1]
end

print(translate("postgresql", find).text)
-- Prints: SELECT "books"."id" FROM "books" WHERE "books"."title" = $1
print(translate("mysql", find).text)
-- Prints: SELECT `books`.`id` FROM `books` WHERE `books`.`title` = ?
print(translate("sqlserver", find).text)
-- Prints: SELECT [books].[id] FROM [books] WHERE [books].[title] = @p1
print(translate("sqlite", find).parameters[1])
-- Prints: Dune

-- SQL Server writes RETURNING as OUTPUT; MySQL has no equivalent.
local add = query.insert(books, { "title" }):values({ "Dune" }):returning(books.id)
print(translate("sqlserver", add).text)
-- Prints: INSERT INTO [books] ([title]) OUTPUT INSERTED.[id] VALUES (@p1)

---@type boolean, any
local ok, err = pcall(translate, "mysql", add)
print(ok, err.context.reason)
-- Prints: false	unsupported_capability
```

Les dialectes diffèrent, et le traducteur le dit au lieu de deviner. Une construction que le dialecte n’a pas (`FULL JOIN`
sur MySQL, un `ALTER COLUMN` sur SQLite) lève une `TranslationError` de raison `unsupported_feature`. `RETURNING` dépend du
serveur : MariaDB 10.5 et suivants, SQLite 3.35 et suivants et PostgreSQL l’ont ; SQL Server l’écrit `OUTPUT` ; MySQL n’en a
pas. Quand la version rapportée par le pilote est trop ancienne, ou inconnue, la raison est `unsupported_capability`. SQL
Server pagine avec `OFFSET ... FETCH`, qui exige un `ORDER BY` : un `limit` sans `ordering` est refusé
(`ordering_required`).

Chaque dialecte connaît aussi les limites de sa base. Un `decimal` au-delà des chiffres que la base stocke, ou un
`varchar` plus long qu’elle ne le permet, est refusé (`type_limit`) au lieu d’être envoyé. Le descripteur d’un pilote
rapporte les mêmes faits (`sql.dialect.describe`) : `capabilities.type_limits`, et `capabilities.transactional_ddl`, qui
dit si un changement de schéma est annulé avec sa transaction (PostgreSQL, SQLite et SQL Server) ou validé aussitôt
(MySQL et MariaDB). Les traducteurs implémentent aussi `hecate.query.Evaluator` : `sql.evaluator(descripteur):compile(arbre)`
renvoie un plan avec les instructions et les paramètres, sans rien envoyer.
