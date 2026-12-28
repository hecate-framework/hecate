---
description: Parler à PostgreSQL avec hecate.postgresql - se connecter avec une URL et TLS, s’authentifier avec SCRAM-SHA-256, lier des paramètres, savoir comment les valeurs sont traduites, charger des données avec COPY, écouter les notifications, annuler une instruction et se remettre des erreurs.
order: 12
source_hash: 666ce65843ecb881
---

# Utiliser PostgreSQL

*La bibliothèque garde ses livres dans PostgreSQL. Comment se connecter, quelle valeur Lua correspond à quelle colonne, et que se passe-t-il quand une instruction échoue ?*

`hecate.postgresql` est le pilote de PostgreSQL pour [`hecate.sql`](use-sql.md) : il implémente les interfaces de ce paquet
(`Driver`, `Connection`, `Statement`) et réussit sa suite de conformité, de sorte que le pool, les transactions et les classes
d’erreurs de `hecate.sql` fonctionnent avec lui sans changement. Il parle lui-même la version 3 du protocole
frontend/backend, en Lua, au-dessus de `hecate.net` : il n’y a pas de `libpq` et rien à compiler. Chaque appel *suspend* la
coroutine en cours pendant qu’il attend.

## Se connecter

`postgresql.connect(target)` prend une URL ou une table d’options et rend une connexion (une valeur `<close>`). L’URL est
`postgresql://user:password@host:port/database`, avec les options de requête `sslmode`, `application_name` et
`connect_timeout`.

<!-- example: packages/postgresql/examples/hecate.postgresql.parse_url.lua -->
```lua
-- A PostgreSQL URL gives the options of `postgresql.connect`.
-- `sslmode` says whether TLS is used (`require`, `verify-ca` and
-- `verify-full` all verify the certificate).
local postgresql = require("hecate.postgresql")

local options = postgresql.parse_url("postgresql://app:s3cret@db.example.org:5433/bookshelf?sslmode=require&application_name=web")
print(options.host, options.port, options.database)
-- Prints: db.example.org	5433	bookshelf
print(options.user, options.tls, options.application_name)
-- Prints: app	true	web
```

- **TLS.** `sslmode=require` (ainsi que `verify-ca` et `verify-full`, qui ont ici le même sens) demande TLS et vérifie le
  certificat avec le magasin de confiance du système, complété par `tls = { ca_pem = ... }` pour une autorité de
  certification privée ; la vérification ne peut pas être désactivée. Sans `sslmode`, TLS est exigé pour tout hôte qui n’est
  pas local. Pour `localhost` et les adresses de bouclage, le choix par défaut est `sslmode=prefer`, qui utilise TLS quand le
  serveur le propose et une connexion en clair sinon ; `sslmode=disable` (`tls = false` dans une table d’options) ne
  l’utilise jamais. Un hôte qui commence par `/` est le répertoire d’une socket Unix.
- **Limites de temps.** L’ouverture d’une session est limitée à 10 secondes (`connect_timeout`). Bornez une requête avec
  `reactor.deadline(seconds, connection.query, connection, text)` : à l’expiration, il est demandé au serveur d’annuler
  l’instruction et la connexion est fermée (un pool la remplace).
- **Authentification.** Le pilote prend en charge `trust`, `scram-sha-256` (la méthode par défaut depuis PostgreSQL 14) et
  `password` (le mot de passe en clair, refusé sauf si la connexion est chiffrée ou si `allow_cleartext_auth = true`). Il ne
  prend **pas** en charge `md5` (cette méthode exige MD5, [OQ-45](../../../../../docs/open-questions.md)), Kerberos, GSSAPI
  ni SSPI : la connexion échoue avec `AuthenticationError` et `context.reason = "unsupported_method"`. Pour pouvoir vous
  authentifier, changez le mot de passe du rôle avec `password_encryption = 'scram-sha-256'`. SCRAM-SHA-256 exige le rock
  `luasodium` (ADR 0030) ; le mot de passe n’est jamais envoyé, et le pilote vérifie que le serveur connaît le vérificateur.
- **Un pool.** `postgresql.Driver()` est un `hecate.sql.Driver` : `sql.Pool({ driver = postgresql.Driver(), url = url })`.

## Lier des paramètres

Écrivez `?` ou `:name` et passez les valeurs à part : elles ne deviennent jamais du SQL. Sans paramètres, l’instruction
passe par le protocole de requête simple (et peut contenir plusieurs instructions) ; avec des paramètres, le pilote la
prépare une fois par session, la garde dans un cache, et lie les valeurs dans le format du type que le serveur a inféré.
`connection:prepare(text)` donne une `Statement` que vous exécutez autant de fois que voulu. Une valeur qui ne convient pas à
son paramètre (`70000` pour un `smallint`) lève `ArgumentError` avant que quoi que ce soit ne soit envoyé, et le message ne
la cite jamais.

<!-- example: packages/postgresql/examples/hecate.postgresql.connect.lua -->
```lua
-- Connect, bind parameters and read the result. `HECATE_POSTGRESQL_URL`
-- names the server (default postgresql://postgres@127.0.0.1:5432/postgres);
-- the parameters travel apart from the text.
local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")

reactor.run(function()
  local url = os.getenv("HECATE_POSTGRESQL_URL") or "postgresql://postgres@127.0.0.1:5432/postgres"
  local connection <close> = postgresql.connect(url)
  local result = connection:query("SELECT ?::int4 + ?::int4 AS total, ?::text AS name", { 40, 2, "Ada" })
  local row = assert(result:first())
  print(row.total, row.name)
  -- Prints: 42	Ada
  print(result:columns()[1].type)
  -- Prints: integer
end)
```

## Savoir quelle valeur Lua correspond à quel type

| PostgreSQL | Lua |
|---|---|
| `smallint`, `integer`, `bigint`, `oid` | entier |
| `real`, `double precision` | flottant (`NaN` et les infinis tels que Lua les a) |
| `numeric` | `sql.Decimal` (exact, jamais un flottant ; `NaN` et `Infinity` en texte) |
| `boolean` | booléen |
| `text`, `varchar`, `char`, `name` | chaîne |
| `bytea` | chaîne d’octets |
| `date` | `sql.Date` |
| `timestamp`, `timestamptz` | `sql.Timestamp` (le décalage du fuseau horaire de la session ; `timestamp` a le décalage 0) |
| `uuid` | `sql.Uuid` |
| `json`, `jsonb` | le texte JSON (décodez-le avec `hecate.json`) |
| tableaux | une liste, imbriquée pour plusieurs dimensions ; un élément NULL est `sql.NULL` |
| NULL | `sql.NULL` |
| tout le reste (`interval`, `time`, intervalles de valeurs, ...) | le texte que le serveur envoie |

Une date hors des années 1 à 9999, `infinity` et les valeurs du même genre reviennent en texte, car une `sql.Date` ne peut
pas les contenir.

<!-- example: packages/postgresql/examples/hecate.postgresql.codecs.lua -->
```lua
-- The type mapping: values the server sends become Lua values (a
-- `numeric` is a `Decimal`, never a float; NULL is `sql.NULL`), and Lua
-- values are encoded for the type the server inferred.
local sql = require("hecate.sql")
local codecs = require("hecate.postgresql.codecs")

local list = codecs.decode(1007, 0, "{1,2,NULL}") -- an int4[] in text format
print(#list, list[2], list[3] == sql.NULL)
-- Prints: 3	2	true
print(codecs.decode(1700, 0, "-12.50").text)
-- Prints: -12.50
print(tostring(codecs.decode(1082, 0, "2024-02-29")))
-- Prints: 2024-02-29
print(codecs.array_literal({ "a,b", 'say "hi"', sql.NULL }))
-- Prints: {"a,b","say \"hi\"",NULL}
```

## Savoir quelle erreur est survenue

Une erreur du serveur devient la classe de `hecate.sql` que désigne son SQLSTATE (`IntegrityViolationError`, `SyntaxError`,
`SerializationFailureError`, ...), avec `context.sqlstate`, `severity` et, quand le serveur les donne, `schema`, `table`,
`column`, `datatype` et `constraint`. Le message est le message principal du serveur ; les champs DETAIL et CONTEXT ainsi que
la requête interne du serveur sont abandonnés, car ils citent la ligne ou la valeur qui a échoué, et le message d’une
exception de données (classe `22` de SQLSTATE) se contente de nommer la condition. Après une erreur, la session est de
nouveau utilisable : le pilote lit d’abord jusqu’au `ReadyForQuery` du serveur. Un échec du transport, une violation du
protocole ou une annulation de l’attente ferment au contraire la connexion, car le flux ne peut plus être rapproché des
requêtes ; le pool écarte une telle connexion.

## Envoyer plusieurs instructions à la fois

`connection:pipeline(function(p) p:query(...) ... end)` envoie les instructions en une seule écriture et rend la liste de
leurs résultats dans l’ordre. Une erreur n’arrête que son instruction (chacune a son propre point de synchronisation) et
apparaît dans la liste comme une valeur ; à l’intérieur d’une transaction, les instructions suivantes échouent avec le
SQLSTATE `25P02` jusqu’à l’annulation de la transaction (`ROLLBACK`).

## Charger et lire des données en masse

`connection:copy_from("COPY t FROM STDIN", source)` envoie les fragments d’une liste ou d’une fonction et rend le nombre de
lignes ; si la source lève une erreur, le chargement est annulé sur le serveur et l’erreur est relevée.
`connection:copy_to(statement, sink)` appelle la destination (`sink`) pour chaque fragment. Le format (texte, CSV, binaire)
est celui de l’instruction.

<!-- example: packages/postgresql/examples/hecate.postgresql.Connection.copy_from.lua -->
```lua
-- Load rows with `COPY ... FROM STDIN` and read them back with
-- `COPY ... TO STDOUT`. A chunk may split a row anywhere.
local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")

reactor.run(function()
  local url = os.getenv("HECATE_POSTGRESQL_URL") or "postgresql://postgres@127.0.0.1:5432/postgres"
  local connection <close> = postgresql.connect(url)
  connection:execute("CREATE TEMP TABLE books (id int, title text)")
  print(connection:copy_from("COPY books FROM STDIN", { "1\tDune\n2\tEmma", "\n3\tUlysses\n" }))
  -- Prints: 3
  local rows, chunks = connection:copy_to("COPY (SELECT * FROM books ORDER BY id) TO STDOUT")
  print(rows, (assert(chunks)[2]:gsub("\n", "")))
  -- Prints: 3	2	Emma
end)
```

## Écouter les notifications

`connection:listen(channel)` abonne la session à un canal ; `connection:notify(channel, payload)` envoie. Les notifications
qui arrivent pendant qu’une instruction s’exécute sont mises en file (ou données à `on_notification`) ;
`connection:next_notification()` attend la suivante et peut être annulé par une échéance sans rien perdre. Réservez une
connexion à l’écoute, car l’attente occupe la connexion. Une notification (`postgresql.Notification`) et un avis reçu par
`on_notice` (`postgresql.Notice`) sont des valeurs en lecture seule.

<!-- example: packages/postgresql/examples/hecate.postgresql.Connection.listen.lua -->
```lua
-- LISTEN and NOTIFY: one connection listens, another sends. The payload
-- is bound, never written into SQL.
local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")

reactor.run(function()
  local url = os.getenv("HECATE_POSTGRESQL_URL") or "postgresql://postgres@127.0.0.1:5432/postgres"
  local listener <close> = postgresql.connect(url)
  local sender <close> = postgresql.connect(url)
  listener:listen("bookshelf_events")
  sender:notify("bookshelf_events", "a book was added")
  local notification = reactor.deadline(5, listener.next_notification, listener)
  print(notification.channel, notification.payload)
  -- Prints: bookshelf_events	a book was added
end)
```

## Arrêter une instruction en cours

`connection:cancel()`, appelé depuis un autre calcul, envoie une demande d’annulation sur une nouvelle connexion (avec TLS
quand la session l’utilise) ; l’instruction échoue avec le SQLSTATE `57014` et la session reste utilisable. L’annulation se
fait au mieux, sans garantie : le serveur ne répond jamais à une demande. Un appel annulé, ou dont l’échéance
(`reactor.deadline`) expire, envoie lui-même la demande puis ferme la connexion, car sa réponse reste non lue ; appelez
`cancel` vous-même si vous voulez conserver la session.

## Ce qu’il ne fait pas

La réplication logique ; les authentifications `md5`, Kerberos, GSSAPI et SSPI ; la liaison de canal de SCRAM
(*channel binding*, `SCRAM-SHA-256-PLUS`) ; la normalisation SASLprep d’un mot de passe non ASCII ; le format binaire des
dates, de `numeric` et des tableaux (ils voyagent en texte).
