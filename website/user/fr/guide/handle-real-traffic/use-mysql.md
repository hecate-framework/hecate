---
description: Parler à MySQL et MariaDB avec hecate.mysql - se connecter avec une URL et TLS, s’authentifier avec caching_sha2_password, lier des paramètres, savoir comment les valeurs sont converties, exécuter des transactions et se remettre des erreurs.
order: 14
source_hash: 58c0706dba93b0be
---

# Utiliser MySQL et MariaDB

*La bibliothèque garde ses livres dans MySQL, ou dans MariaDB. Comment me connecter, quelle valeur Lua correspond à quelle colonne, et que se passe-t-il quand une instruction échoue ?*

`hecate.mysql` est le pilote de MySQL et MariaDB pour [`hecate.sql`](use-sql.md) : il implémente les interfaces de ce
paquet (`Driver`, `Connection`, `Statement`) et réussit sa suite de conformité, de sorte que le pool, les transactions et
les classes d’erreurs de `hecate.sql` fonctionnent avec lui sans changement. Le protocole est celui de la bibliothèque
Rust `sqlx`, dans un module natif du paquet (`lua tools/run.lua build-native mysql` depuis les sources). Chaque appel
*suspend* la coroutine en cours pendant qu’il attend.

## Se connecter

`mysql.connect(cible)` prend une URL ou une table d’options et renvoie une connexion (une valeur `<close>`). L’URL est
`mysql://user:password@host:3306/database` (le schéma `mariadb` est accepté aussi), avec l’option de requête `tls`.

<!-- example: packages/mysql/examples/hecate.mysql.connect.lua -->
```lua
-- Connect, bind parameters and read the result. `HECATE_MYSQL_URL` names
-- the server (default mysql://root@127.0.0.1:3306/mysql); the parameters
-- travel apart from the text, in the binary protocol.
local reactor = require("hecate.reactor")
local mysql = require("hecate.mysql")

reactor.run(function()
  local url = os.getenv("HECATE_MYSQL_URL") or "mysql://root@127.0.0.1:3306/mysql"
  local connection <close> = mysql.connect(url)
  local result = connection:query("SELECT CAST(? AS SIGNED) + CAST(? AS SIGNED) AS total, ? AS name", { 40, 2, "Ada" })
  local row = assert(result:first())
  print(row.total, row.name)
  -- Prints: 42	Ada
end)
```

- **TLS.** Pour un hôte qui n’est pas local, TLS est exigé et le certificat comme le nom sont vérifiés ; une table
  d’options ajoute une autorité privée (`tls = { ca_pem = ... }`) à celles du système, qui restent de confiance
  ([OQ-197](../../../../../docs/open-questions.md)). Pour `localhost` et les adresses de bouclage, le défaut
  est `prefer` : chiffré quand le serveur le propose, **sans vérification**, raison pour laquelle il est refusé pour tout
  autre hôte. `?tls=false` ne chiffre jamais.
- **Authentification.** `caching_sha2_password`, le défaut de MySQL 8 et suivants, et `mysql_native_password`,
  qu’utilise MariaDB. L’authentification complète de `caching_sha2_password` exige TLS
  ([OQ-186](../../../../../docs/open-questions.md)) : sans lui, la connexion échoue avec `AuthenticationError`.
- **Session.** `utf8mb4`, le fuseau horaire UTC, le mode SQL du serveur.
- **Un pool.** `mysql.Driver()` est un `hecate.sql.Driver` : `sql.Pool({ driver = mysql.Driver(), url = url })`.
- **Quel serveur.** `connection:is_mariadb()` et `connection:descriptor()` distinguent MariaDB de MySQL et donnent la
  version ; `hecate.sql` suit le descripteur pour choisir son traducteur, et `RETURNING` est disponible depuis MariaDB 10.5.

## Lier des paramètres

Écrivez `?` ou `:name` et passez les valeurs à part : elles ne deviennent jamais du SQL. Un appel exécute **une**
instruction, préparée et gardée dans le cache de la session (`statement_cache_size`, 100 par défaut).
`connection:prepare(texte)` signale tout de suite les erreurs d’une instruction et donne une `Statement` que vous
exécutez plusieurs fois.

## Savoir quelle valeur Lua est quel type

| MySQL et MariaDB | Lua |
|---|---|
| `TINYINT`, `SMALLINT`, `INT`, `BIGINT` | entier |
| `FLOAT`, `DOUBLE` | flottant |
| `DECIMAL` | `sql.Decimal` (exact, jamais un flottant) |
| `CHAR`, `VARCHAR`, `TEXT` | chaîne |
| `BLOB`, `BINARY`, `JSON`, `BIT` | chaîne d’octets (décodez un `JSON` avec `hecate.json`) |
| `DATE` | `sql.Date` |
| `DATETIME`, `TIMESTAMP` | `sql.Timestamp` (décalage 0 : la colonne ne contient aucun fuseau) |
| `TIME`, une date nulle | le texte envoyé par le serveur |
| NULL | `sql.NULL` |

Un `Timestamp` de décalage non nul est refusé comme paramètre, car un `DATETIME` n’a pas de fuseau : convertissez-le
d’abord en UTC.
`sql.Decimal`, `sql.Date`, `sql.Timestamp` et `sql.Uuid` sont liés comme leur texte. Il n’y a pas de tableaux : un
`sql.Array` est refusé. Une colonne `BOOLEAN` est un `TINYINT(1)`, relu sous la forme 0 ou 1 ; l’ORM le lit comme un
booléen quand l’attribut déclare `types.boolean`.

## Exécuter une transaction

`connection:transaction(fn)` valide quand la fonction retourne et annule quand elle lève une erreur ; dans une
transaction, elle ouvre un point de sauvegarde. Le niveau d’isolation et le mode d’accès sont fixés par
`SET TRANSACTION` juste avant une transaction la plus externe. MySQL et MariaDB **valident à chaque instruction DDL** :
un changement de schéma dans une transaction n’est pas défait par une annulation (`hecate.sql` le sait : ses traducteurs
MySQL et MariaDB rapportent `transactional_ddl = false`).

Certaines erreurs font annuler par le serveur **toute** la transaction, et pas la seule instruction en échec : un
interblocage, et l’expiration de l’attente d’un verrou quand le serveur active `innodb_rollback_on_timeout`. Capturer une
telle erreur ne conserve pas la transaction : chaque instruction suivante lève `TransactionError`, et `transaction` aussi.
Relancez la transaction entière.

<!-- example: packages/mysql/examples/hecate.mysql.Connection.transaction.lua -->
```lua
-- A transaction commits when the function returns and rolls back when it
-- raises; a unique violation is an IntegrityViolationError. Run it on a
-- server whose `HECATE_MYSQL_URL` user may create temporary tables.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local mysql = require("hecate.mysql")

reactor.run(function()
  local url = os.getenv("HECATE_MYSQL_URL") or "mysql://root@127.0.0.1:3306/mysql"
  local connection <close> = mysql.connect(url)
  connection:execute("CREATE TEMPORARY TABLE books (isbn VARCHAR(20) PRIMARY KEY)")
  connection:transaction(function()
    connection:execute("INSERT INTO books VALUES (?)", { "978-0" })
  end)
  local ok, err = pcall(connection.execute, connection, "INSERT INTO books VALUES (?)", { "978-0" })
  ---@cast err any
  print(ok, core.is_instance_of(err, sql.IntegrityViolationError), err.context.kind)
  -- Prints: false	true	unique
end)
```

## Savoir quelle erreur est survenue

Une erreur du serveur devient la classe de `hecate.sql` que désignent son SQLSTATE et le nom de son code
(`IntegrityViolationError` avec `context.kind` valant `unique`, `foreign_key`, `not_null` ou `check`,
`DeadlockDetectedError`, ...), avec `context.native_code` et `context.sqlstate`. Un message qui citerait une valeur ne
nomme que la condition. Après une erreur du serveur, la session est de nouveau utilisable ; un échec du transport ou une
violation du protocole ferme la connexion, et le pool l’écarte.

## Savoir ce qu’un pool conserve

Quand une connexion retourne dans un pool, une transaction restée ouverte est annulée et les verrous nommés sont
relâchés. Une connexion qui a exécuté `SET`, `USE`, `CALL`, une table temporaire, une variable utilisateur ou toute autre
chose qui reste dans la session est fermée, et le pool en ouvre une nouvelle : rien n’atteint la requête suivante, au prix
d’une nouvelle authentification. Réglez sur le serveur ce dont chaque session a besoin, plutôt qu’à chaque usage.

## Ce qu’il ne fait pas

Le protocole X ; plusieurs instructions dans un même appel ; au-delà du dernier ensemble de résultats d’un `CALL` ; l’échange RSA de
`caching_sha2_password` sans TLS ; la compression ; la demande `LOAD DATA LOCAL INFILE` d’un serveur.
