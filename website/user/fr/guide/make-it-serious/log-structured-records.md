---
description: Faites dire à l’étagère ce qu’elle a fait - écrivez des enregistrements structurés avec hecate.log, choisissez une gravité et une destination, marquez chaque enregistrement d’une requête avec son identifiant, cachez les mots de passe et les jetons par leur nom, et gardez le volume sous contrôle.
order: 5
source_hash: 2d02069c941d2db1
---

# Journaliser des enregistrements structurés

*Quand quelque chose se passe dans mon application, comment le retrouver après coup, sous une forme où je peux chercher, sans écrire un secret dans un fichier ?*

L’étagère écrit déjà dans son journal sans que vous le demandiez. Le framework journalise une requête refusée, une
poignée de main échouée, un `500`. Votre propre code a aussi des choses à dire : un livre a été ajouté, une requête était
lente. Cette page montre comment les dire pour qu’une personne puisse les lire et qu’un programme puisse les chercher,
comment marquer tous les enregistrements d’une requête avec le même identifiant, et comment s’assurer qu’un mot de passe
n’atteint jamais le journal. Le code prolonge le projet de [Configurer une application](configure-an-application.md) :
`examples/bookshelf-configured`.

## 1. Un enregistrement, pas une ligne de texte

Un journal à l’ancienne est une phrase : `User ada failed to log in from 10.0.0.5 after 3 tries`. Pour compter les échecs
d’un utilisateur, un programme doit analyser de l’anglais. Un **enregistrement** (*record*) est le même événement avec
ses parties gardées séparées : un message qui ne change jamais (`login failed`), et des **champs** nommés (`user`,
`address`, `tries`). Un programme lit les champs. Une personne lit le message.

```mermaid
flowchart TD
    C["votre code<br/>logger:warning(message, fields)"] --> S{"assez urgent ?<br/>la gravité du journaliseur"}
    S -->|"non"| D["écarté<br/>rien n'est construit"]
    S -->|"oui"| R["enregistrement<br/>message, champs, contexte"]
    R --> X["masquage<br/>secrets cachés"]
    X --> K1["destination : console"]
    X --> K2["destination : lignes JSON"]
    X --> K3["destination : fichier"]
```

Un **journaliseur** (*logger*) reçoit l’appel et décide s’il le garde. Une **[gravité](../../reference/glossary.md#logging)**
(*severity*) est l’urgence d’un enregistrement. Le journaliseur en a une, et n’enregistre que ce qui est au moins aussi
urgent. Ce qu’il garde devient un enregistrement, les secrets sont cachés, et l’enregistrement part vers ses
**destinations** (*sinks*) : des objets qui l’écrivent quelque part (l’écran, un fichier, un collecteur). Les sections
suivantes suivent le schéma, de l’appel à la destination.

## 2. Écrire un enregistrement

Le script `tour/logging.lua` écrit des enregistrements par un journaliseur dont la destination collecte les lignes
qu’elle écrirait, pour que vous puissiez les lire. Lancez-le depuis le répertoire du projet avec
`hecate run tour/logging.lua`.

<!-- example: examples/bookshelf-configured/tour/logging.lua -->
```lua
-- What a log record is: a message, named fields and a context, written as
-- JSON by a sink. Run it from the project directory:
-- `hecate run tour/logging.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")

--- Rewrites a JSON line as indented JSON, members in alphabetical order, so
--- that the output is the same on every run.
local function pretty(line)
  return json.encode(json.decode(line), { pretty = true, canonical = true })
end

-- The lines that the sink writes. A real process writes them to its output.
local lines = {}
local sink = log.JsonLinesSink({
  output = function(line) lines[#lines + 1] = line end,
})
-- A fixed clock keeps the timestamp the same on every run.
local logger = log.Logger({
  name = "bookshelf",
  sinks = { sink },
  clock = function() return 1764633600 end,
})

-- A record is a message and named fields, not a sentence to parse.
logger:warning("slow query", { millis = 120, table = "books" })
print(pretty(lines[1]))
-- Prints: {
--   "code": 4,
--   "fields": {
--     "millis": 120,
--     "table": "books"
--   },
--   "logger": "bookshelf",
--   "message": "slow query",
--   "severity": "warning",
--   "timestamp": "2025-12-02T00:00:00Z"
-- }

-- The severity of the logger is the least urgent one it records.
logger:debug("not recorded")
print(#lines, logger:is_enabled("debug"), logger:is_enabled("warning"))
-- Prints: 1	false	true

-- A child logger adds a context to every record it writes.
local importer = logger:with_context({ job = "import-2026-12" })
importer:informational("started", { rows = 3 })
print(pretty(lines[2]))
-- Prints: {
--   "code": 6,
--   "context": {
--     "job": "import-2026-12"
--   },
--   "fields": {
--     "rows": 3
--   },
--   "logger": "bookshelf",
--   "message": "started",
--   "severity": "informational",
--   "timestamp": "2025-12-02T00:00:00Z"
-- }
```

Regardez le premier enregistrement. Le message est `slow query`, une constante. Les données sont dans `fields` :
`millis` et `table`. L’enregistrement a aussi la `severity` (`warning`) et son `code` (4), le `logger` qui l’a écrit, et
un `timestamp` en UTC. Une `JsonLinesSink` écrit un tel objet par ligne, ce qu’attend une plateforme de journaux. (Le
script réécrit la ligne en JSON indenté aux membres triés uniquement pour que vous puissiez la lire. Une vraie
destination écrit une seule ligne compacte.)

Les gravités sont les huit de la [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424), de la plus urgente à la moins
urgente : `emergency`, `alert`, `critical`, `error`, `warning`, `notice`, `informational` et `debug`. Il n’y a pas de
`info`. Chacune est une méthode du journaliseur : `logger:warning(message, fields?)`. La gravité par défaut d’un
journaliseur est `informational`. Le deuxième affichage montre la règle : avec `informational`, l’appel `debug` n’a rien
construit, il reste donc une seule ligne, et `is_enabled` vous dit à l’avance si un appel serait enregistré, ce qui sert
avant de construire un champ coûteux.

Deux règles pour un bon enregistrement :

- **Le message est constant.** Mettez les données dans les champs, jamais dans le texte. `logger:warning("slow query", { millis =
  120 })` peut être compté. `logger:warning("slow query took " .. millis)` ne le peut pas.
- **Un champ est un nom et une valeur** (une chaîne, un nombre, un booléen, ou une table de ceux-ci). Les champs ne sont
  pas validés, gardez donc des noms stables : ce sont les colonnes de votre journal.

Le dernier enregistrement du script a un `context`. Un **contexte du journaliseur** (*logger context*) est un ensemble
de champs qu’un journaliseur ajoute à chaque enregistrement qu’il écrit. `with_context(fields)` renvoie un journaliseur
enfant qui les porte, et l’enfant partage les destinations de son parent. C’est ainsi qu’un traitement, une requête ou une
connexion marque ce qu’elle journalise. La section suivante montre une meilleure manière pour les requêtes.

> [!NOTE] Pour en savoir plus : les erreurs dans les enregistrements
> Le journaliseur ne traite pas spécialement les objets d’erreur : le message doit être une chaîne. Pour journaliser un
> échec, mettez les données stables dans des champs, par exemple `{ code = err.code }`. La
> [spécification](https://github.com/hecate-framework/hecate/blob/main/docs/architecture/logging.md) explique pourquoi et
> ce qui n’est pas encore fourni.

## 3. Choisir où vont les enregistrements : les destinations

Une destination est n’importe quel objet doté d’une méthode `write(record)` qui ne suspend pas. Quatre sont fournies :

- `ConsoleSink` écrit une ligne lisible par un humain par enregistrement : `timestamp SEVERITY [logger] message key=value ...`,
  avec les caractères de contrôle échappés. Elle est faite pour une personne devant un terminal. Une table dans un champ
  est affichée `{...}`.
- `JsonLinesSink` écrit un objet JSON par ligne, comme ci-dessus. Elle est faite pour une machine.
- `FileSink` ajoute des lignes JSON à un fichier, de façon synchrone. Elle ne fait pas de rotation du fichier et le crée
  avec les permissions que le processus laisse ; appelez `close()` à la fin.
- `MemorySink` garde les enregistrements en mémoire. Elle est faite pour les tests.

Vous les construisez rarement à la main dans une application. Les clés du framework de la page précédente le font :
`logging.sinks` les nomme (`console`, `json_lines`, `file`), `logging.severity` fixe la gravité, et `logging.severities`
donne à un journaliseur nommé une gravité à lui. L’étagère les utilise déjà. `config/development.lua` fixe
`logging.severity` à `debug`, et `config/production.lua` fixe `logging.sinks` à `json_lines` pour le collecteur. Le noyau
construit le journaliseur à partir de ces clés au démarrage et l’installe comme **journaliseur par défaut**,
`log.default()`, que tout code peut demander quand il journalise. C’est ainsi que le domaine de l’étagère écrit ses
enregistrements :

```lua
log.default():informational("book added", { book_id = book.id, isbn = book.isbn })
```

Sans configuration, `log.default()` est un journaliseur de console sur le flux d’erreur standard à `informational`, si
bien qu’un `500` n’est jamais muet. Demandez le journaliseur au moment de journaliser, pas une fois pour toutes au
chargement, afin d’obtenir celui que l’application a installé.

## 4. Marquer chaque enregistrement d’une requête

Quand deux clients utilisent l’étagère en même temps, leurs enregistrements s’entremêlent. Pour lire l’histoire d’une
requête, chaque enregistrement qu’elle produit doit porter le même identifiant. Passer un journaliseur avec un contexte
à travers chaque fonction marcherait, et serait fastidieux. hecate offre un meilleur outil : le
**[contexte ambiant](../../reference/glossary.md#concurrency)** (*ambient context*), un ensemble de liaisons que voit un
calcul en cours d’exécution, et dont héritent les calculs qu’il démarre. `log.bind(fields, fn)` exécute `fn` avec
`fields` ajoutés à chaque enregistrement journalisé entre-temps, **par ce code, par ce qu’il appelle, et par les calculs
qu’il démarre avec `fork`**. Personne ne passe rien.

Un [filtre](../handle-real-traffic/filters.md) est l’endroit où le lier, parce qu’un filtre enveloppe chaque requête.
Voici `src/bookshelf/request_context.lua` :

<!-- example: examples/bookshelf-configured/src/bookshelf/request_context.lua -->
```lua
-- A filter that tags every log record of a request with the id of the
-- request, so that the records of one request can be found together.
local log = require("hecate.log")

local request_context = {}

--- A filter. The id is the value of the header field `X-Request-Id` when the
--- client sent one, else a number that counts the requests of this process.
---@return hecate.kernel.Filter
function request_context.filter()
  local count = 0
  return {
    handle = function(_, request, next)
      count = count + 1
      local id = request.fields:get("X-Request-Id") or ("r-" .. count)
      -- Everything logged while `next` runs, by this request and by the
      -- computations it starts, carries `request_id`.
      return log.bind({ request_id = id }, next, request)
    end,
  }
end

return request_context
```

Un filtre est une table avec une fonction `handle(self, request, next)`. Celui-ci lit l’identifiant que le client a
envoyé dans `X-Request-Id`, ou compte les requêtes, puis appelle `next(request)` (la suite de la chaîne, puis l’action) à
l’intérieur de `log.bind`. L’application le liste parmi ses filtres globaux, si bien que chaque requête y passe. La
section 7 de [Configurer une application](configure-an-application.md) montrait `main.lua` ; le filtre est ajouté là où
les options de l’application sont assemblées, dans `src/bookshelf/init.lua`.

```mermaid
sequenceDiagram
    participant C as client
    participant F as filtre
    participant A as action
    participant D as domaine
    C->>F: POST /books, X-Request-Id req-42
    F->>A: log.bind(request_id = req-42)
    A->>D: add_book
    D-->>D: journalise "book added"
    Note over D: l'enregistrement porte request_id req-42
```

Le domaine ne sait rien des identifiants de requête. Il journalise `book added`, et l’enregistrement sort marqué. Le
script `tour/request_log.lua` démarre l’étagère avec un journaliseur qui collecte ses enregistrements et envoie deux
requêtes.

<!-- example: examples/bookshelf-configured/tour/request_log.lua -->
```lua
-- The records of a request: the same id on all of them. Run it from the
-- project directory: `hecate run tour/request_log.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Rewrites a JSON line as indented JSON, members in alphabetical order, so
--- that the output is the same on every run.
local function pretty(line)
  return json.encode(json.decode(line), { pretty = true, canonical = true })
end

-- The records of the application, as lines of JSON. A fixed clock keeps the
-- timestamp the same on every run.
local records = {}
local logger = log.Logger({
  name = "bookshelf",
  clock = function() return 1764633600 end,
  sinks = { log.JsonLinesSink({ output = function(line) records[#records + 1] = line end }) },
})
-- The domain asks `log.default()`. A real application has the logger that
-- the kernel builds from the `logging.*` keys installed at boot.
log.set_default(logger)

reactor.run(function()
  local client = test.boot(bookshelf.options({ logger = logger }))
  client:post("/authors", { json = { name = "Frank Herbert" } })

  -- The filter of the bookshelf tags every record of a request with its id.
  -- The domain logs a book added; the id is the one the client sent.
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
    fields = { ["X-Request-Id"] = "req-42" },
  })
  print(pretty(records[1]))
  -- Prints: {
  --   "code": 6,
  --   "context": {
  --     "request_id": "req-42"
  --   },
  --   "fields": {
  --     "book_id": 1,
  --     "isbn": "9780441172719"
  --   },
  --   "logger": "bookshelf",
  --   "message": "book added",
  --   "severity": "informational",
  --   "timestamp": "2025-12-02T00:00:00Z"
  -- }

  -- A request that breaks the contract is refused before the action runs:
  -- the kernel records it, with the same kind of context.
  client:post("/books", {
    json = { title = "" },
    fields = { ["X-Request-Id"] = "req-43" },
  })
  print(pretty(records[2]))
  -- Prints: {
  --   "code": 4,
  --   "context": {
  --     "request_id": "req-43"
  --   },
  --   "fields": {
  --     "codes": [
  --       "required",
  --       "required",
  --       "min_length"
  --     ],
  --     "method": "POST",
  --     "path": "/books",
  --     "reason": "invalid_input",
  --     "status": 422
  --   },
  --   "logger": "bookshelf",
  --   "message": "request refused",
  --   "severity": "warning",
  --   "timestamp": "2025-12-02T00:00:00Z"
  -- }

  -- A book refused by the domain (a duplicate ISBN) is a problem below 500:
  -- a normal answer, so it logs nothing.
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  print(#records)
  -- Prints: 2
end)
```

Remarquez le premier enregistrement. Le domaine a écrit `book_id` et `isbn` ; le **contexte** contient
`request_id: req-42`, qui vient du filtre, et le code qui a journalisé ne l’a jamais mentionné. Le deuxième
enregistrement est celui du framework. Une requête qui enfreint le contrat n’atteint jamais votre action, et le noyau
journalise le refus à `warning` avec la méthode, le chemin **sans sa chaîne de requête**, le statut, une `reason` et les
`codes` des violations, jamais une valeur. Il porte l’identifiant de sa propre requête. Enfin le script compte les
enregistrements après un ISBN en double : toujours deux. Un problème en dessous de `500` est une réponse normale, pas un
incident, et ne journalise rien. Une erreur qui n’est pas un problème, ou un `500`, est journalisée à `error` avec la
cause et la trace d’appels.

Le contexte propre d’un journaliseur l’emporte sur le contexte ambiant, et `log.bind` doit s’exécuter dans un calcul que
le réacteur gère, ce qu’est chaque requête et chaque `reactor.run`.

> [!NOTE] Pour en savoir plus : le contexte ambiant
> `log.bind` est la face « journalisation » d’un mécanisme général : des valeurs qu’un calcul voit et dont ses enfants
> héritent, une exception au passage de tout de façon explicite.
> [Le modèle de concurrence](../concurrency-and-processes/concurrency-model.md) dit comment un calcul démarré avec `fork`
> en hérite, et pourquoi elles sont immuables.

## 5. Cacher ce qui ne doit jamais être écrit

Un journal est lu par plus de monde que la base de données, et conservé plus longtemps. Trois fuites sont classiques : un
mot de passe dans un champ, un en-tête `Authorization` copié dans un enregistrement, et un jeton interpolé dans un
message. Les deux premières ont un outil. La troisième a une règle.

Le script `tour/redaction.lua` montre les outils.

<!-- example: examples/bookshelf-configured/tour/redaction.lua -->
```lua
-- What never reaches the log: secrets, by name and by wrapper. Run it from
-- the project directory: `hecate run tour/redaction.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")

local lines = {}
local sink = log.JsonLinesSink({
  output = function(line) lines[#lines + 1] = line end,
})
-- The names of `log.DEFAULT_REDACT` are protected: this is what the logger of
-- the application is built with.
local logger = log.Logger({ sinks = { sink }, redact = log.DEFAULT_REDACT })

--- The `fields` of the last record, as indented JSON.
local function last_fields()
  local record = json.decode(lines[#lines])
  return json.encode(record.fields, { pretty = true, canonical = true })
end

-- By name, at any depth, whatever the case of the name.
logger:error("login failed", {
  user = "ada",
  password = "hunter2",
  headers = { Authorization = "Bearer abc.def" },
})
print(last_fields())
-- Prints: {
--   "headers": {
--     "Authorization": "[redacted]"
--   },
--   "password": "[redacted]",
--   "user": "ada"
-- }

-- By wrapper: a `Secret` is hidden under any name.
logger:error("payment refused", { card = log.Secret("4111 1111 1111 1111") })
print(last_fields())
-- Prints: {
--   "card": "[redacted]"
-- }

-- Your own names: copy the list, add to the copy, give it to the logger.
local names = table.move(log.DEFAULT_REDACT, 1, #log.DEFAULT_REDACT, 1, {})
names[#names + 1] = "email"
local own = log.Logger({ sinks = { sink }, redact = names })
own:informational("signed up", { email = "ada@example.org", plan = "free" })
print(last_fields())
-- Prints: {
--   "email": "[redacted]",
--   "plan": "free"
-- }

-- Redaction looks at field names, never at the text of a message.
logger:error("login failed for hunter2")
print(json.decode(lines[#lines]).message)
-- Prints: login failed for hunter2
```

- **Par le nom.** Un journaliseur doté de `redact = { "password", ... }` enveloppe dans un secret la valeur de tout champ
  portant l’un de ces noms avant qu’une destination la voie. La correspondance ignore la casse, descend sur 16 niveaux
  de profondeur, et couvre les champs et le contexte. Dans le premier enregistrement, `password` et `Authorization`
  (imbriqué dans `headers`) sont cachés, et `user` ne l’est pas. La liste `log.DEFAULT_REDACT` contient les noms dont
  presque toute application a besoin : `password`, `passwd`, `secret`, `client_secret`, `token`, `access_token`,
  `refresh_token`, `id_token`, `api_key`, `apikey`, `x-api-key`, `private_key`, `authorization`,
  `proxy-authorization`, `cookie`, `set-cookie`, `session`, `sessionid`, `csrf`, `database_url`, `dsn` et `connection_string`. Le journaliseur que le noyau construit
  à partir de la configuration l’utilise. Pour ajouter vos propres noms, mettez-les dans la clé `logging.redact`
  (variable `HECATE_LOGGING__REDACT`, séparés par des virgules) : ils sont ajoutés à la liste, qui n’est jamais
  remplacée. Pour un journaliseur à vous, copiez la liste comme le fait le script, parce que la liste elle-même ne peut
  pas être modifiée. Un `Logger` simple sans `redact` ne cache rien.
- **Par l’enveloppe.** `log.Secret(value)` marque une valeur qu’aucune destination n’affiche, quel que soit le nom de
  son champ. Le secret de la configuration en est un : `hecate.load_configuration` enveloppe avec lui, ce qui explique
  que le mot de passe de la page précédente soit en sûreté dans un enregistrement.
- **Jamais dans le texte libre.** Le dernier affichage est la limite de la règle. Le masquage regarde les **noms**, et
  un secret écrit dans un message (`"login failed for " .. password`) est affiché tel quel. Il en va de même d’un secret
  dans le message d’une erreur que vous levez. Mettez les valeurs dans des champs nommés, ou laissez-les de côté :
  `logger:warning("login failed", { user = id })`.

Deux autres endroits contiennent des secrets par accident. Un champ imbriqué dans une table simple est masqué, mais un
champ à l’intérieur d’un objet à métatable, comme `request.fields`, n’est pas inspecté : copiez les quelques champs dont
vous avez besoin dans une table simple. Et le chemin d’une route comme `/users/{email}` est journalisé par le framework
sans sa chaîne de requête mais **avec** ses paramètres de chemin, il écrit donc l’adresse e-mail dans chaque
enregistrement d’une requête échouée. [Avant la mise en production](before-going-to-production.md) les liste comme des
points à vérifier.

## 6. Garder le volume sous contrôle

Une application occupée écrit beaucoup, et une destination lente ralentit les requêtes qui l’attendent. Deux décorateurs
répondent aux deux problèmes.

`log.LimitedSink({ sink = ..., sample = 0.1, rate = 100 })` enveloppe une destination. `sample` garde une fraction des
enregistrements et `rate` en transmet au plus autant par seconde (un seau à jetons). Les enregistrements au moins aussi
urgents que `exempt` (`warning` par défaut) passent toujours, vous ne perdez donc jamais un avertissement à cause de
l’échantillonnage. `dropped()` compte ce qui a été écarté.

`log.AsyncSink({ sink = ..., capacity = 1024 })` enveloppe une destination de sorte que `write` met seulement
l’enregistrement en file et n’attend jamais : un calcul à part écrit la file vers la cible.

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

Remarquez les trois nombres : deux enregistrements attendaient dans la file, deux ont atteint la cible après `close()`,
et aucun n’a été écarté. Quand la file est pleine, l’enregistrement est **écarté et compté**, jamais attendu : la
contre-pression, ici, est une perte. Appelez `close()` avant la fin du calcul principal, parce qu’un calcul de vidange
qui attend encore des enregistrements est un interblocage pour le réacteur. La clé `logging.async = true` enveloppe pour
vous chaque destination que construit la configuration dans une `AsyncSink`. Sa limite est celle ci-dessus : au-delà de
1024 enregistrements en file, elle écarte en silence, et le journaliseur construit à partir de la configuration ne vous
donne pas accès au compte.

## Ce que vous avez maintenant

L’étagère écrit des enregistrements, pas des phrases : un message constant et des champs nommés. La configuration choisit
leur gravité et leur destination. Chaque enregistrement d’une requête porte l’identifiant de la requête, lié une fois
dans un filtre. Les mots de passe et les jetons sont cachés par leur nom, les secrets par l’enveloppe, et vous connaissez
la seule chose que le masquage ne peut pas faire.

## Pour aller plus loin

- [Construire une application avec des modules fonctionnels](build-an-application.md) : la page suivante. L’étagère
  gagne une troisième fonctionnalité, et le code est organisé pour que chacune ait sa place, un service et son propre
  contrôleur.
- [Avant la mise en production](before-going-to-production.md) : les points de journalisation sous forme de liste de
  vérifications : la gravité, les destinations, les permissions de fichier, ce que le framework enregistre et ce qu’il
  n’enregistre pas.
- [Filtres](../handle-real-traffic/filters.md) : la chaîne de responsabilité dont `request_context` fait partie, avec
  l’authentification et CORS.
- [Configurer une application](configure-an-application.md) : les clés `logging.*`, et comment le secret reste
  enveloppé.
- [Tester une application](../start/test-an-application.md) : collectez les enregistrements d’un test dans une
  `MemorySink` et faites des assertions dessus, comme le font les tests du projet.
- Référence : [`hecate.log`](../../reference/log/index.md).

## Pour approfondir

### Ce que le framework enregistre

À `informational` et au-dessus, le noyau enregistre l’adresse d’écoute, les workers qu’il démarre et recharge et les
signaux qu’il reçoit (`notice`), une erreur non gérée d’une action (`error`), une requête que le client a provoquée
(`warning`, `request refused`), une poignée de main TLS échouée (`warning`, avec l’adresse du pair) et les échecs
d’acceptation d’une connexion. L’enregistrement d’une erreur non gérée contient la méthode, le chemin sans sa requête, la
classe et le code de l’erreur, son message et la trace d’appels. Tant que `errors.expose_details` vaut `false`, les
causes de l’erreur sont nommées seulement par classe et par code, jamais par leurs messages : une erreur de pilote
enveloppée ne peut pas amener son texte dans le journal.

### Un journaliseur sans la configuration

`log.Logger(options)` accepte `severity`, `sinks`, `name`, `context`, `context_provider`, `redact` et `clock`. Le
`context_provider` remplace le lecteur par défaut des champs liés. Une `clock` est une fonction qui renvoie des secondes
depuis l’epoch ; la valeur par défaut est `os.time`, des secondes entières, et une valeur fractionnaire donne des
millisecondes dans les lignes JSON. Une destination qui lève une erreur ne fait jamais échouer l’appelant : le
journaliseur la compte dans `logger:failures()`.
