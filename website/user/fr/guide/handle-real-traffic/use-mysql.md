---
description: Parler à MySQL et MariaDB avec hecate.mysql - se connecter avec une URL et TLS, s’authentifier avec caching_sha2_password, lier des paramètres, savoir comment les valeurs sont converties, exécuter des transactions et se remettre des erreurs.
order: 14
source_hash: 9214078b27651eb5
---

# Utiliser MySQL et MariaDB

*La bibliothèque garde ses livres dans MySQL, ou dans MariaDB. Comment me connecter, quelle valeur Lua correspond à quelle colonne, et que se passe-t-il quand une instruction échoue ?*

`hecate.mysql` est le pilote de MySQL et MariaDB pour [`hecate.sql`](use-sql.md) : il implémente les interfaces de ce
paquet (`Driver`, `Connection`, `Statement`) et réussit sa suite de conformité, de sorte que le pool, les transactions et
les classes d’erreurs de `hecate.sql` fonctionnent avec lui sans changement. Il parle lui-même le protocole
client/serveur, en Lua, au-dessus de `hecate.net` : il n’y a pas de bibliothèque cliente et rien à compiler. Chaque appel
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

- **TLS.** `?tls=true` exige TLS et vérifie le certificat avec le magasin du système (une table d’options donne une
  autorité privée avec `tls = { ca_pem = ... }`) ; la vérification ne peut pas être désactivée. `?tls=prefer` utilise TLS
  quand le serveur l’offre ; sans l’option, la connexion est en clair.
- **Authentification.** Le pilote prend en charge `caching_sha2_password`, le défaut de MySQL 8 et suivants. Son chemin
  rapide fonctionne sur toute connexion ; l’authentification complète exige TLS, car l’alternative (la clé RSA du serveur)
  n’est pas implémentée ([OQ-186](../../../../../docs/open-questions.md)). Il ne prend **pas** en charge
  `mysql_native_password`, qui exige SHA-1 ([OQ-45](../../../../../docs/open-questions.md)) : la connexion échoue avec
  `AuthenticationError`. Changez le compte pour `caching_sha2_password` afin de vous connecter. Le SHA-256 du brouillage
  vient du rock `luasodium` (ADR 0030).
- **Jeu de caractères.** La session parle `utf8mb4` dès le premier paquet ; il n’y a rien à configurer.
- **Un pool.** `mysql.Driver()` est un `hecate.sql.Driver` : `sql.Pool({ driver = mysql.Driver(), url = url })`.
- **Quel serveur.** `connection:is_mariadb()` et `connection:descriptor()` distinguent MariaDB de MySQL et donnent la
  version ; `hecate.sql` suit le descripteur pour choisir son traducteur, et `RETURNING` est disponible depuis MariaDB 10.5.

## Lier des paramètres

Écrivez `?` ou `:name` et passez les valeurs à part : elles ne deviennent jamais du SQL. Sans paramètres, l’instruction
passe par le protocole texte ; avec des paramètres, le pilote la prépare, l’exécute et la ferme, et lie les valeurs selon
leur type. `connection:prepare(texte)` donne une `Statement` que vous exécutez plusieurs fois, puis fermez.

## Savoir quelle valeur Lua est quel type

| MySQL et MariaDB | Lua |
|---|---|
| `TINYINT`, `SMALLINT`, `INT`, `BIGINT` | entier |
| `FLOAT`, `DOUBLE` | flottant |
| `DECIMAL` | `sql.Decimal` (exact, jamais un flottant) |
| `CHAR`, `VARCHAR`, `TEXT` | chaîne |
| `BLOB`, `BINARY`, `JSON` | chaîne d’octets (décodez un `JSON` avec `hecate.json`) |
| `DATE` | `sql.Date` |
| `DATETIME`, `TIMESTAMP` | `sql.Timestamp` (décalage 0 : la colonne ne contient aucun fuseau) |
| `TIME`, une date nulle | le texte envoyé par le serveur |
| NULL | `sql.NULL` |

Un `Timestamp` de décalage non nul est refusé comme paramètre, car un `DATETIME` n’a pas de fuseau : convertissez-le
d’abord en UTC.

## Exécuter une transaction

`connection:transaction(fn)` valide quand la fonction retourne et annule quand elle lève une erreur ; dans une
transaction, elle ouvre un point de sauvegarde. Le niveau d’isolation et le mode d’accès sont fixés par
`SET TRANSACTION` juste avant une transaction la plus externe. MySQL et MariaDB **valident à chaque instruction DDL** :
un changement de schéma dans une transaction n’est pas défait par une annulation (`hecate.sql` le sait : ses traducteurs
MySQL et MariaDB rapportent `transactional_ddl = false`).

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

## Ce qu’il ne fait pas

Le protocole X ; `mysql_native_password` et l’échange RSA de `caching_sha2_password` sans TLS ; la compression ; la
requête `LOAD DATA LOCAL INFILE` d’un serveur (elle est refusée).
