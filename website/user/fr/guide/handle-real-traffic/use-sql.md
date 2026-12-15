---
description: Parler à une base SQL avec hecate.sql - se connecter depuis une URL, partager un pool entre les requêtes, exécuter une transaction avec points de sauvegarde, passer les paramètres sans risque, savoir quelle erreur est survenue, et tester sans laisser de lignes derrière soi.
order: 11
source_hash: 9fbba1f3f837b55a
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

<!-- example: packages/sql/examples/hecate.sql.parse_url.lua -->
```lua
-- A connection URL names the driver; `redact_url` hides the password so the URL can be logged.
local sql = require("hecate.sql")

local url = "postgresql://app:s3cret@db.example.org:5433/bookshelf"
print(sql.parse_url(url).host)
-- Prints: db.example.org
print(sql.redact_url(url))
-- Prints: postgresql://app:***@db.example.org:5433/bookshelf
```

## Passer des paramètres, ne jamais construire du texte

Écrivez `$1`, `$2` (par position) ou `:title` (par nom) dans une instruction, et donnez les valeurs à part. On emploie un
seul style par instruction, jamais les deux. Le pilote traduit les paramètres vers son propre style et envoie les valeurs
séparément du texte : une valeur ne peut donc jamais devenir du SQL. Le `NULL` de SQL est `sql.NULL`, car le `nil` de Lua ne
peut pas figurer dans une liste.

## Partager les connexions avec un pool

Une connexion sert une tâche à la fois. Un `sql.Pool` prête des connexions et les reprend : `pool:with(function(connection)
... end)` en acquiert une, exécute la fonction, et rend la connexion quoi qu’il arrive. Si aucune connexion n’est libre avant
l’échéance d’acquisition, l’appel échoue avec `PoolTimeoutError` au lieu d’attendre indéfiniment. Le pool vérifie la santé
d’une connexion avant de la prêter, la retire après sa durée de vie maximale ou son temps d’inactivité, réinitialise sa
session au retour, et écarte celle qui a échoué pour une autre raison qu’une erreur de base (un appel annulé a pu laisser une
réponse non lue). `pool:stats()` compte les connexions libres, prêtées et en attente.

## Exécuter une transaction

`sql.transaction(connection, fn)` envoie `BEGIN`, exécute `fn`, puis `COMMIT` si elle retourne et `ROLLBACK` si elle lève une
erreur (qui est relevée ensuite). Une transaction dans une autre est un **point de sauvegarde** : son échec n’annule que sa
propre part. Les options donnent le niveau d’isolation (`read committed`, `repeatable read`, `serializable`) et `read_only`,
sur la transaction la plus externe.

<!-- example: packages/sql/examples/hecate.sql.transaction.lua -->
```lua
-- A transaction commits when the function returns and rolls back when it fails; a nested one is a savepoint.
-- The fake driver stands in for a real one (`hecate.postgresql`, `hecate.sqlite`, ...): it records what it is sent.
local sql = require("hecate.sql")

local connection = sql.FakeDriver():connect("fake://")

sql.transaction(connection, function(tx)
  connection:execute("INSERT INTO books (title) VALUES ($1)", { "Dune" })
  local ok = pcall(sql.transaction, connection, function()
    connection:execute("INSERT INTO books (title) VALUES ($1)", { "Dune" })
    error("duplicate title", 0)
  end)
  print(ok)
  -- Prints: false
end)

local sent = {}
for _, statement in ipairs(connection.statements) do sent[#sent + 1] = statement.text end
print(table.concat(sent, "; "))
-- Prints: BEGIN; INSERT INTO books (title) VALUES ($1); SAVEPOINT hecate_sp_2; INSERT INTO books (title) VALUES ($1); ROLLBACK TO SAVEPOINT hecate_sp_2; RELEASE SAVEPOINT hecate_sp_2; COMMIT
```

La profondeur est gardée par connexion : deux tâches ne doivent donc pas partager une connexion à l’intérieur d’une
transaction, et le pool ne la prête qu’à une seule à la fois.

## Savoir quelle erreur est survenue

Tout échec est une `DatabaseError`, et le code SQLSTATE du serveur choisit la sous-classe : `IntegrityViolationError`
(unicité, clé étrangère, non nul), `SerializationFailureError` et `DeadlockDetectedError` (rejouer la transaction),
`SyntaxError`, `ConnectionError`, `PoolTimeoutError`, `TransactionError`. Attrapez la classe sur laquelle vous pouvez agir
et laissez remonter les autres. Un message d’erreur ne contient jamais la valeur d’un paramètre.

## Observer ce qui s’exécute

`sql.Instrumentation` enregistre chaque instruction comme un événement de débogage, avertit quand l’une dépasse un seuil,
tient des compteurs, et appelle un point d’accroche que vous lui donnez. Elle journalise le texte d’une instruction et sa
durée, **jamais les paramètres**.

## Tester sans laisser de lignes

`sql.fixture.transactional(case, { connect = ... })` ouvre une transaction avant chaque test et l’annule après lui : un test
voit une base propre et la laisse propre ; le code testé utilise des points de sauvegarde. Quand des processus de test
s’exécutent en parallèle sur une même base, `worker_schema` donne à chacun son propre schéma. `sql.FakeDriver` répond des
résultats scénarisés et enregistre chaque instruction et ses paramètres, pour les tests qui n’ont pas besoin de serveur ;
`sql.conformance.add` est la suite que tout pilote doit réussir.

## Ce qui n’est pas encore là

Les traducteurs de l’arbre d’expressions de `hecate.query` vers chaque dialecte, et `connection:execute(expression)`,
viendront avec le paquet `query`.
