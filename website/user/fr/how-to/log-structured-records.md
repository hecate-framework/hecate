---
description: Journaliser des enregistrements structurés avec hecate.log, attacher un contexte à un journaliseur, masquer les secrets et limiter le volume.
hecate: "0.x"
lua: "5.5"
order: 7
source_revision: 76389cebbaa19104cfd5ef494ef13ec4ba2138b8
---

# Journaliser des enregistrements structurés

Ce guide montre comment écrire des enregistrements structurés avec `hecate.log`. Il est écrit pour hecate 0.x et
Lua 5.5.

Un enregistrement est un message avec sa gravité et des champs nommés, pas une ligne de texte libre.

## Créer un journaliseur et écrire des enregistrements

Un `Logger` a trois parties :

- une [gravité](../reference/glossary.md#logging) (*severity*), la moins urgente qu’il enregistre (`informational` par
  défaut) ;
- des puits (*sinks*), les objets qui reçoivent ses enregistrements ;
- un contexte facultatif, des champs ajoutés à chaque enregistrement.

<!-- example: packages/log/examples/hecate.log.Logger.lua -->
```lua
-- A logger drops what is less urgent than its severity, adds its context to
-- every record and hands the rest to its sinks.
local log = require("hecate.log")

local sink = log.MemorySink()
local logger = log.Logger({ severity = "informational", sinks = { sink } }):with_context({ request = "r-1" })

logger:debug("not recorded")
logger:warning("slow query", { millis = 120 })
local record = sink:records()[1]
print(("%d %s %s %s"):format(#sink:records(), record.message, record.context.request, record.fields.millis))
-- Prints: 1 slow query r-1 120
```

Les gravités sont les huit de la RFC 5424, de `emergency` à `debug`. Chacune est une méthode du journaliseur :
`logger:warning(message, fields?)`.

Un appel moins urgent que la gravité du journaliseur ne construit aucun enregistrement. Un puits qui lève une erreur ne
fait jamais échouer l’appelant.

## Ajouter un contexte à chaque enregistrement

`with_context(fields)` renvoie un journaliseur enfant. Son contexte est figé : chaque enregistrement qu’il écrit porte
`fields`.

Pour étiqueter chaque enregistrement d’une requête, enveloppez le travail dans `log.bind(fields, fn)`. Il lie les champs
dans le [contexte ambiant](../reference/glossary.md#concurrency) (*ambient context*), les valeurs visibles par un calcul
en cours et héritées par les calculs qu’il démarre avec `fork` ou détache. Un journaliseur sans `context_provider`
ajoute les champs liés à ses enregistrements :

```lua
local log = require("hecate.log")
local reactor = require("hecate.reactor")

local sink = log.MemorySink()
local logger = log.Logger({ sinks = { sink } })

reactor.run(function()
  log.bind({ request_id = "r-1" }, function()
    reactor.join(reactor.fork(function()
      logger:informational("forked work")
    end))
  end)
end)
print(sink:records()[1].context.request_id)
-- Prints: r-1
```

`log.bind` doit s’exécuter dans une coroutine gérée par le réacteur, comme ici dans `reactor.run`.

## Choisir un puits

| Puits | Écrit |
|---|---|
| `ConsoleSink({ output = ... })` | une ligne lisible par enregistrement, caractères de contrôle échappés |
| `JsonLinesSink({ output = ... })` | un objet JSON par ligne |
| `FileSink({ path = ... })` | des lignes JSON ajoutées à un fichier, de façon synchrone ; appelez `close()` à la fin |
| `MemorySink({ capacity = ... })` | rien : il conserve les enregistrements, pour les tests |

Un puits est un objet doté d’une méthode `write(record)` qui ne suspend pas.

Un journaliseur transmet chaque enregistrement à tous ses puits. `logger:failures()` compte combien de fois un puits a
levé une erreur en écrivant un enregistrement.

## Masquer les secrets

Enveloppez une valeur dans `log.Secret`. Aucun puits ne la rend, à n’importe quelle profondeur d’un enregistrement :
elle apparaît comme `[redacted]`. La valeur reste accessible par `reveal()`.

<!-- example: packages/log/examples/hecate.log.Secret.lua -->
```lua
-- A secret is never rendered by a sink, whatever the depth of the field
-- that holds it.
local log = require("hecate.log")

local lines = {}
local logger = log.Logger({ sinks = { log.JsonLinesSink({ output = function(line) lines[#lines + 1] = line end }) } })

logger:error("login failed", { user = "ada", password = log.Secret("hunter2") })
print(("%s %s"):format(lines[1]:find("hunter2", 1, true) == nil, lines[1]:find("[redacted]", 1, true) ~= nil))
-- Prints: true true
```

### Masquer des champs par leur nom

Pour protéger plutôt des champs par leur nom, donnez au journaliseur `redact = { "password", "token" }`. Les valeurs des
champs portant ces noms sont enveloppées dans un `Secret` avant qu’un puits ne les voie. La correspondance :

- ignore la casse ;
- descend jusqu’à 16 niveaux de profondeur ;
- couvre les champs et le contexte.

Le journaliseur par défaut (`log.default()`) masque déjà les noms de `log.DEFAULT_REDACT` :

`password`, `passwd`, `secret`, `client_secret`, `token`, `access_token`, `refresh_token`, `id_token`, `api_key`,
`apikey`, `x-api-key`, `private_key`, `authorization`, `proxy-authorization`, `cookie`, `set-cookie`, `session`,
`sessionid` et `csrf`.

Ne modifiez pas la liste. Pour l’étendre, copiez-la et passez la copie à un journaliseur à vous :

```lua
local names = table.move(log.DEFAULT_REDACT, 1, #log.DEFAULT_REDACT, 1, {})
names[#names + 1] = "ssn"
local logger = log.Logger({ redact = names })
```

Un `Logger` simple sans `redact` ne masque rien.

### Ce que le masquage ne couvre pas

Le masquage se fait par nom de champ exact. Il ne couvre jamais le texte libre. Un secret écrit dans un message est
imprimé, comme dans `logger:error("login failed for " .. token)`. Passez-le plutôt comme un champ.

## Limiter le volume

Enveloppez un puits dans `log.LimitedSink({ sink = ..., sample = 0.1, rate = 100 })` :

- `sample` garde une fraction des enregistrements ;
- `rate` transmet au plus autant d’enregistrements par seconde (seau à jetons, capacité `burst`).

Les enregistrements au moins aussi urgents que `exempt` (`warning` par défaut) passent toujours. `dropped()` compte ce
qui a été écarté.

## Garder les puits lents hors du chemin de la requête

Enveloppez un puits dans `log.AsyncSink({ sink = ..., capacity = 1024 })`. `write` ne fait que mettre l’enregistrement
en file : il ne suspend donc jamais. Un calcul de vidage écrit les enregistrements vers la cible.

<!-- example: packages/log/examples/hecate.log.AsyncSink.lua -->
```lua
-- An asynchronous sink queues records and writes them from a drain
-- computation: logging never waits for the target. `close` flushes what is
-- queued and stops the drain computation.
local reactor = require("hecate.reactor")
local log = require("hecate.log")

reactor.run(function()
  local memory = log.MemorySink()
  local async = log.AsyncSink({ sink = memory, capacity = 128 })
  local logger = log.Logger({ sinks = { async } })

  logger:informational("first")
  logger:informational("second")
  local waiting = async:pending()
  async:close()
  print(("%d %d %d"):format(waiting, #memory:records(), async:dropped()))
end)
-- Prints: 2 2 0
```

Quand la file est pleine, l’enregistrement est abandonné et compté (`dropped()`) : la contre-pression est une perte,
jamais une attente.

- `flush()` suspend jusqu’à ce que ce qui est en file ait été écrit.
- `close()` vide la file, puis arrête le calcul de vidage.

Appelez `close()` avant la fin du calcul principal. Un calcul de vidage qui attend encore des enregistrements est un
interblocage pour le réacteur.

## Voir aussi

- [Configurer une application](configure-an-application.md) : les clés `logging.*`.
- [Avant la mise en production](before-going-to-production.md) : la journalisation et le masquage dans un déploiement.
- Référence : [`hecate.log`](../reference/log/index.md)
