---
description: Parler à Redis, Valkey ou KeyDB avec hecate.redis - se connecter depuis une URL, exécuter des commandes, envoyer un pipeline en une seule écriture, exécuter une transaction avec MULTI et EXEC, s’abonner à des canaux, et savoir ce qu’il advient de la connexion quand un appel est annulé.
order: 10
source_hash: 587fd0ddc07b2d2d
---

# Utiliser Redis

*La bibliothèque veut un cache et un moyen de prévenir d’autres processus qu’un livre a changé. Comment parler à Redis, et que ne faut-il pas faire sur une connexion ?*

`hecate.redis` est un client pour Redis et les serveurs qui parlent son protocole (Valkey, KeyDB). Il est écrit en Lua au-dessus de
`hecate.net` : il n’a besoin d’aucune compilation native, et chaque appel *suspend* la coroutine en cours pendant qu’il attend le réseau.
Il parle RESP3 et se replie sur RESP2 quand le serveur ne connaît pas `HELLO 3`. C’est un client, pas un mappeur : vous envoyez
des commandes et vous lisez des réponses.

## Se connecter et exécuter une commande

`redis.connect` prend une URL (`redis://[utilisateur[:mot de passe]@]hôte[:port][/base]`, `rediss://` pour TLS) ou une table
d’options (`host`, `port`, `username`, `password`, `database`, `tls`, `protocol`, `client_name`). Il s’authentifie et choisit
la base avant de rendre la main. Il n’y a pas d’option de délai : bornez l’appel avec `reactor.deadline` ; une authentification qui ne se termine pas ferme la connexion. Une réponse nulle vaut `nil`.

<!-- example: packages/redis/examples/hecate.redis.connect.lua -->
```lua
-- Connect, set a value and read it back. `HECATE_REDIS_URL` names the server
-- (default redis://127.0.0.1:6379); a null reply is nil.
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local connection <close> = redis.connect(url)
  connection:command("SET", "example:greeting", "hello", "EX", 60)
  print(connection:command("GET", "example:greeting"))
  -- Prints: hello
  print(connection:command("GET", "example:absent"))
  -- Prints: nil
  connection:command("DEL", "example:greeting")
end)
```

Une réponse se traduit ainsi en Lua : chaînes et entiers tels quels, doubles en flottants, booléens en booléens, tableaux et
ensembles en listes, dictionnaires en tables, grands nombres en chaînes. Un nul dans une liste ne peut pas être `nil` : c’est
`redis.null`. Une erreur du serveur (`WRONGTYPE`, `NOAUTH`, ...) est levée comme `redis.RedisError`, et `err.context.kind` en est le premier mot.
Le message est le texte du serveur (sans caractères de contrôle, coupé à 512 octets) et peut reprendre des arguments de votre commande : journalisez `err.context.kind` et
`err.context.command`, pas le message.

## Envoyer un pipeline

Un pipeline écrit toutes ses commandes d’un coup et lit toutes les réponses ensuite : un aller-retour au lieu d’un par
commande. Les réponses arrivent dans l’ordre des commandes. Une commande qui échoue n’arrête pas les autres : sa réponse est une
valeur `RedisError` à sa position.

<!-- example: packages/redis/examples/hecate.redis.Connection.pipeline.lua -->
```lua
-- A pipeline: one write, one reply per command, in order. A failing command
-- is a RedisError value at its position; the others ran.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local connection <close> = redis.connect(url)
  local replies = connection:pipeline(function(pipeline)
    pipeline:command("SET", "example:counter", 10)
    pipeline:command("INCR", "example:counter")
    pipeline:command("LPUSH", "example:counter", "x") -- the key holds a string
    pipeline:command("GET", "example:counter")
  end)
  print(#replies, replies[1], replies[2], replies[4])
  -- Prints: 4	OK	11	11
  print(core.is_instance_of(replies[3], redis.RedisError), replies[3].context.kind)
  -- Prints: true	WRONGTYPE
  connection:command("DEL", "example:counter")
end)
```

## Exécuter une transaction

`connection:transaction` envoie `MULTI`, vos commandes et `EXEC` en une écriture et rend les réponses d’`EXEC`. Redis n’annule
pas une commande qui échoue à l’exécution : c’est une valeur dans la liste. Une commande refusée à la mise en file (une commande
inconnue) fait lever à `EXEC` une `RedisError` de genre `EXECABORT`. Pour un verrouillage optimiste, envoyez `WATCH` avec `command` sur
une connexion qu’aucune autre coroutine n’utilise, puis `transaction` : si une clé surveillée a changé, `TransactionAbortedError` est levée.

<!-- example: packages/redis/examples/hecate.redis.Connection.transaction.lua -->
```lua
-- A transaction: MULTI, the commands and EXEC in one write. With WATCH on a
-- connection of its own, a key changed by someone else aborts the transaction.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local connection <close> = redis.connect(url)
  local other <close> = redis.connect(url)
  connection:command("SET", "example:balance", 100)
  local replies = connection:transaction(function(transaction)
    transaction:command("DECRBY", "example:balance", 30)
    transaction:command("INCRBY", "example:other", 30)
  end)
  print(replies[1], replies[2])
  -- Prints: 70	30

  connection:command("WATCH", "example:balance")
  other:command("SET", "example:balance", 0) -- someone else writes
  local ok, err = pcall(connection.transaction, connection, function(transaction)
    transaction:command("DECRBY", "example:balance", 10)
  end)
  print(ok, core.is_instance_of(err, redis.TransactionAbortedError))
  -- Prints: false	true
  connection:command("DEL", "example:balance", "example:other")
end)
```

## Publier et s’abonner

`connection:subscribe(canaux, motifs)` met la connexion en mode abonnement et rend une `Subscription` qui la possède : ouvrez une
autre connexion pour publier ou exécuter des commandes. `subscription:next()` attend le message suivant et rend
`{ kind, channel, payload, pattern? }`, ou nil quand l’abonnement est fermé. `subscription:messages()` les itère.
`subscribe`, `psubscribe`, `unsubscribe` et `punsubscribe` modifient les abonnements pendant qu’une autre coroutine attend dans `next`.
Des coroutines qui attendent en même temps dans `next` reçoivent chacune un message.

<!-- example: packages/redis/examples/hecate.redis.Connection.subscribe.lua -->
```lua
-- Publish and subscribe: a subscription owns its connection, so the
-- publisher uses another one.
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local publisher <close> = redis.connect(url)
  local subscription <close> = redis.connect(url):subscribe({ "example:news" }, { "example:log.*" })
  local received = reactor.fork(function()
    return { subscription:next(), subscription:next() }
  end)
  -- PUBLISH returns the number of receivers: retry until registered
  while publisher:command("PUBLISH", "example:news", "hello") == 0 do reactor.sleep(0.01) end
  while publisher:command("PUBLISH", "example:log.error", "boom") == 0 do reactor.sleep(0.01) end
  local first, second = table.unpack(reactor.join(received))
  print(first.kind, first.channel, first.payload)
  -- Prints: message	example:news	hello
  print(second.kind, second.pattern, second.channel, second.payload)
  -- Prints: pmessage	example:log.*	example:log.error	boom
end)
```

## Annulation et partage d’une connexion

Des coroutines peuvent partager une connexion : chaque échange la garde jusqu’à la lecture de ses réponses, donc les réponses
correspondent toujours aux requêtes. Si un échange est annulé (une échéance) ou échoue sur le transport, la connexion **est fermée**,
car le flux ne peut plus être rapproché des requêtes ; les appels suivants lèvent `StateError`. Donnez à une commande lente comme `BLPOP`
sa propre connexion. L’attente dans `subscription:next()` fait exception : l’annuler ne perd rien et l’abonnement reste utilisable.

Les réponses sont bornées (`limits` : `depth`, `elements`, `string_bytes`) pour qu’un serveur défaillant ne puisse
pas faire allouer le client sans limite. Les messages push de RESP3 qui arrivent entre deux réponses sont donnés à l’option `on_push`.

Les scripts Lua, un pool de connexions, le cluster et sentinel ne font pas partie de cette version.
