---
description: Tester une application avec hecate.test, écrire des cas de test, démarrer l’application avec des fakes, envoyer des requêtes sans socket, voir quelles routes un test n’a jamais atteintes, et vérifier des propriétés sur des valeurs générées.
order: 6
source_hash: 783fce32b6e1827a
---

# Tester une application

*Comment vérifier que mon application fait ce que j’ai déclaré, sans démarrer un serveur à la main ?*

Le projet bookshelf a déjà des tests : [Créer votre premier projet](your-first-project.md) a écrit `tests/books_test.lua`.
Ce guide explique de quoi sont faits ces tests et tout ce que `hecate.test` sait faire d’autre. Le paquet est en
**alpha** : les parties listées à la fin ne sont pas encore disponibles.

```mermaid
flowchart TD
    F["tests/books_test.lua"] --> R["hecate test<br/>exécute chaque test"]
    R --> B["test.boot<br/>démarre l’application"]
    B --> C["client<br/>envoie des requêtes<br/>(sans socket)"]
    C --> A["assertions<br/>sur la réponse"]
```

Un test démarre la vraie application, lui envoie des requêtes par un client qui n’ouvre aucun socket, et vérifie les
réponses par des assertions. Il exerce le même chemin de code qu’une requête venue du réseau.

`hecate.test` exécute chaque test dans un réacteur à lui, de sorte qu’un test peut se suspendre, démarrer des
coroutines avec `fork` et attendre comme le code de production. Un test qui laisse des coroutines en cours échoue, et
elles sont annulées : un test ne perturbe donc jamais le suivant.

## Écrire un cas de test

Un cas de test est une classe créée avec `test.Case`. Chaque méthode dont le nom commence par `test_` est un test. Les
méthodes de cycle de vie `set_up` et `tear_down` s’exécutent autour de chaque test, `set_up_case` et `tear_down_case`
autour du cas entier. Les assertions sont des méthodes du cas : `assert_equal` compare des tables structurellement et
liste chaque différence par chemin, et `assert_error` vérifie la classe et le code d’une erreur levée.

<!-- example: packages/test/examples/hecate.test.Runner.lua -->
```lua
-- Declare a test case, run it and read the summary. A test file does the
-- same without the last lines: it declares the case and returns it, and a
-- runner (or `test.run_parallel`) loads the file.
local core = require("hecate.core")
local test = require("hecate.test")

local GreetingTest = test.Case("GreetingTest")

function GreetingTest:test_a_greeting_is_polite()
  self:assert_match("^Hello", "Hello, Ada")
end

function GreetingTest:test_tables_are_compared_by_structure()
  self:assert_equal({ name = "Ada", tags = { "a" } }, { name = "Ada", tags = { "a" } })
end

core.finalise(GreetingTest)

local summary = test.Runner():run({ GreetingTest })
print(summary.total, summary.passed, summary.exit_code)
-- Prints: 2	2	0
```

Un fichier de test renvoie le cas finalisé au lieu de l’exécuter. `test.discover(directory)` trouve les fichiers
`*_test.lua` sous un répertoire, `test.load(path)` en charge un, et `test.Runner` exécute les cas et envoie des
événements à un reporter : le reporter de console dessine une ligne par suite, et `TapReporter`, `JUnitReporter` et
`JsonLinesReporter` écrivent les formats que leurs noms indiquent. Chaque reporter prend une table d’options dont la
fonction `write` reçoit la sortie (par défaut, la sortie standard). `discover` lève une erreur pour un répertoire qu’il
ne peut pas lire : un chemin mal tapé n’est donc jamais une exécution verte, et une exécution sans tests a
`summary.empty = true`. Le résumé d’une exécution porte `exit_code`, qui vaut 0 quand tous les tests ont réussi.

On peut cibler des tests. Les options du runner `filter` (un motif Lua sur le nom complet du test), `cases` (des noms
de cas), `tags` et `exclude_tags` sélectionnent des tests, et `test.parse_arguments(args)` transforme les arguments
d’une ligne de commande (`--filter`, `--case`, `--tag`, `--exclude-tag` et des chemins) en ces options. Un cas déclare
des étiquettes avec `tags`, et un test isolé avec `test_tags`.

## Démarrer l’application

`test.boot(options, overrides)` démarre une application `hecate.kernel` et renvoie un client, l’application et une
couverture de routes. Les `options` sont celles de `kernel.Application`. Chaque surcharge remplace un service **après**
que chaque module a lié le sien : un fake prend donc la place du vrai service, quel que soit celui qui l’a lié. Une
surcharge est `{ key = key, value = object }` pour un objet existant, ou
`{ key = key, definition = class_or_factory, options = {...} }` pour une classe ou une fabrique. Une clé qui n’est pas
liée lève `hecate.container.MissingBindingError`.

Le client envoie des requêtes à l’application sans socket, par le chemin de code du serveur. `get`, `post`, `put`,
`patch`, `delete`, `head` et `request` renvoient la réponse et, quand l’action a levé une erreur, l’échec que le
serveur aurait journalisé. L’option `json` encode une valeur et fixe le type de contenu.

<!-- example: packages/test/examples/hecate.test.boot.lua -->
```lua
-- Boot an application for a test: replace a service by a fake, send requests
-- without a socket, and see which routes the test never reached.
local reactor = require("hecate.reactor")
local kernel = require("hecate.kernel")
local test = require("hecate.test")

local routes = kernel.routes("greetings")
routes:get("/greeting", {
  name = "show_greeting",
  action = function(request)
    return { text = request.services:resolve("greeter") }
  end,
})
routes:delete("/greeting", {
  name = "delete_greeting",
  action = function() return { deleted = true } end,
})

local options = {
  routes = { routes },
  modules = { {
    name = "greetings",
    services = function(c)
      c:bind("greeter", function() return "hello" end,
        { lifetime = "singleton" })
    end,
  } },
}

reactor.run(function()
  -- The override is applied after every module has bound its services.
  local client, _, coverage = test.boot(options, {
    { key = "greeter", value = "fake" },
  })
  local response = client:get("/greeting")
  print(response.status, response:read_content())
  -- Prints: 200	{"text":"fake"}
  print(client:get("/nowhere").status)
  -- Prints: 404
  print(coverage:report())
  -- Prints: 1 of 2 routes exercised
  -- not exercised: delete_greeting
end)
```

Les réponses sont validées par rapport aux schémas que déclarent les routes : une réponse qui rompt le contrat répond
donc `500` dans le test. Passez `validate_responses = false` dans les options pour le désactiver. La couverture liste
les routes nommées qu’une requête a atteintes, `exercised()` et `missed()`, et `report()` affiche les deux (le routeur
de l’application fait la correspondance, avant l’exécution de tout filtre). Une réponse `404`, une `405` et une réponse
`OPTIONS` automatique n’exercent aucune route.

## Vérifier des propriétés

Un test par exemples vérifie les valeurs auxquelles vous avez pensé. Une propriété est vérifiée sur des valeurs
générées à partir d’un schéma : elle couvre donc celles auxquelles vous n’avez pas pensé. `test.generate(schema, seed)`
renvoie une valeur valide, et `test.Generator` donne une suite reproductible avec `next()`. La graine (*seed*) vaut 1
par défaut partout, et la même graine donne les mêmes valeurs sur toutes les plateformes. `check_property` exécute
`runs` valeurs (100 par défaut) d’une propriété, qui échoue en renvoyant `false` ou en levant une erreur, et réduit
(*shrink*) le premier contre-exemple : les entiers se rapprochent de zéro, les chaînes et les tableaux raccourcissent,
les objets perdent des propriétés, et un candidat n’est gardé que si le schéma l’accepte encore.
`Case:assert_property` fait de même dans un test et nomme la graine et le contre-exemple dans l’échec.

<!-- example: packages/test/examples/hecate.test.check_property.lua -->
```lua
-- Check a property over values generated from a schema. A failing property
-- is shrunk to a small counterexample that still conforms to the schema.
local schema = require("hecate.schema")
local test = require("hecate.test")

local age = schema.integer({ minimum = 0, maximum = 120 })

-- A property fails by returning false (or by raising).
local ok = test.check_property(age, function(n) return n >= 0 end)
print(ok.ok, ok.runs)
-- Prints: true	100

-- The seed makes the run reproducible; the counterexample is the smallest
-- failing value the shrinking reached.
local result = test.check_property(age, function(n) return n < 18 end,
  { seed = 7 })
print(result.ok, result.counterexample)
-- Prints: false	18

-- Values that break the schema in exactly one place, with the violation.
local value, expected = test.generate_invalid(age, 1)
print(age:validate(value), expected.code)
-- Prints: false	minimum
```

`generate_invalid` est l’autre sens. Il casse une valeur valide en exactement un endroit et renvoie la violation que
rapporte la validation, avec son `path` JSON Pointer et son `code` : c’est la façon de tester qu’une route refuse ce
qu’elle doit refuser.

## Exécuter des fichiers en parallèle

`test.run_parallel(paths, options)` exécute chaque fichier de test dans un processus worker à lui, avec son propre
réacteur, et renvoie le même résumé que `Runner:run`. Il se suspend : appelez-le donc dans `reactor.run`. L’option
`jobs` est le nombre de workers qui tournent à la fois (2 par défaut), les options du runner `filter`, `cases`, `tags`,
`exclude_tags` et `clock` atteignent chaque worker telles quelles, `reporter` reçoit les événements, et `lua` nomme
l’interpréteur qui exécute un worker (par défaut : celui qui a démarré le script).

Le primaire, le processus qui appelle `run_parallel`, demande d’abord au worker de chaque fichier son plan : `run_started`
annonce donc le total de toute l’exécution. Il exécute ensuite les fichiers `jobs` à la fois. Les événements du premier
fichier non terminé parviennent au reporter au fur et à mesure, et ceux des fichiers suivants attendent leur tour : le
flux a donc la forme d’une exécution séquentielle et une console montre la progression pendant que les fichiers
s’exécutent. Un worker qui ne peut pas démarrer, qui meurt ou qui envoie quelque chose d’illisible devient une suite en
erreur ; il n’arrête jamais l’exécution.

<!-- example: packages/test/examples/hecate.test.run_parallel.lua -->
```lua
-- Run test files in worker processes. The events reach the reporter live and
-- in the order of the files. The test file is written here so that the
-- example stands alone; yours are the `*_test.lua` files of a directory
-- (`test.discover`).
local reactor = require("hecate.reactor")
local test = require("hecate.test")

local directory = os.getenv("TMPDIR") or os.getenv("TEMP") or "/tmp"
local path = directory .. "/hecate_example_greeting_test.lua"
local file = assert(io.open(path, "w"))
file:write([[
local test = require("hecate.test")
local GreetingTest = test.Case("GreetingTest")
function GreetingTest:test_a_greeting() self:assert_match("^Hello", "Hello, Ada") end
return require("hecate.core").finalise(GreetingTest)
]])
file:close()

reactor.run(function()
  local summary = test.run_parallel({ path }, { jobs = 2 })
  print(summary.total, summary.passed, summary.exit_code)
  -- Prints: 1	1	0
end)
os.remove(path)
```

Deux limites : chaque fichier est chargé deux fois, une pour planifier et une pour exécuter, et ce qu’un test affiche
sur sa sortie standard est perdu (sa sortie d’erreur parvient à celle du primaire). Les tests qui utilisent un port fixe
ou une base de données partagée ne doivent pas s’exécuter en même temps : la section suivante dit comment les tenir à
l’écart.

## Empêcher certains tests de s’exécuter ensemble

`hecate test --jobs 4` exécute quatre fichiers de test à la fois. C’est sûr pour des tests qui ne touchent rien de
partagé, et faux pour un test qui écoute sur un port fixe, écrit un fichier fixe ou utilise l’unique base de données du
projet. Il y a deux façons de le dire. Utilisez la première par défaut, et la seconde quand la règle porte sur des
répertoires et non sur des tests.

**Une collection, sur le cas de test (le premier choix).** Donnez au cas le nom de ce qu’il partage :

```lua
local DatabaseTest = test.Case("DatabaseTest")
DatabaseTest.collection = "database"
```

Les fichiers dont les cas sont dans la même collection ne s’exécutent jamais en même temps les uns que les autres, quoi
que dise `--jobs`. Les fichiers d’une autre collection, et ceux sans collection, s’exécutent à côté comme d’habitude. La
règle se trouve à côté du test qui en a besoin : un nouveau fichier de test qui utilise la base de données n’a qu’à
répéter cette ligne, et personne n’a une liste à retenir. C’est la même idée qu’une collection xUnit.

**Des étapes, dans le fichier de projet (pour tout un répertoire).** Les étapes disent quels fichiers s’exécutent
ensemble et lesquels s’exécutent un par un ensuite, d’après le chemin du fichier. Placez-les dans la section `test` de
`hecate.project.lua` :

```lua
return {
  name = "shop",
  test = {
    jobs = 4,
    stages = {
      -- these files run four at a time
      { match = { "/tests/unit/" }, jobs = 4 },
      -- then these, one at a time
      { match = "/tests/integration/", jobs = 1 },
    },
  },
}
```

Un fichier appartient à la première étape dont le `match` (un motif Lua, ou une liste de motifs, sur le chemin du
fichier) lui convient. Une étape sans `match` doit être la dernière et prend le reste. Une étape se termine avant que la
suivante commence, et un fichier qu’aucune étape ne prend s’exécute en dernier, seul, ce qui est le choix sûr pour un
fichier que personne n’a décrit. Les collections s’appliquent encore à l’intérieur d’une étape.

| Vous voulez dire… | Utilisez |
| --- | --- |
| « ce test a besoin de la base de données, ou du port 8080 » | une `collection` sur son cas |
| « tout ce qui est sous `tests/integration` s’exécute un par un » | une étape avec `jobs = 1` |
| « seuls quelques fichiers peuvent s’exécuter ensemble, les autres seuls » | des étapes, avec `jobs` réglé pour la première |

Sans `--jobs` et sans étapes, les fichiers s’exécutent l’un après l’autre dans un seul processus, et ni l’une ni l’autre
ne s’applique.

## Mesurer la couverture de lignes

`test.LineCoverage` enregistre quelles lignes de vos sources s’exécutent. Passez-en un au runner, ou à `run_parallel`,
dont les workers renvoient leurs lignes, puis lisez les chiffres.

<!-- example: packages/test/examples/hecate.test.LineCoverage.lua -->
```lua
-- Record which lines of the sources run while a runner works, then read the
-- figures and the LCOV report. `include` is a Lua pattern on the path of a
-- source; this example records itself.
local core = require("hecate.core")
local test = require("hecate.test")

local function double(n)
  return n * 2
end

local DoubleTest = test.Case("DoubleTest")
function DoubleTest:test_double() self:assert_equal(4, double(2)) end
core.finalise(DoubleTest)

local coverage = test.LineCoverage({ include = "hecate.test.LineCoverage" })
local summary = test.Runner({ coverage = coverage }):run({ DoubleTest })
print(summary.ok, coverage:report().percent > 0)
-- Prints: true	true
print(coverage:lcov():find("^SF:") ~= nil)
-- Prints: true
```

`include` est un motif Lua (ou un prédicat) comparé au chemin de chaque source, avec des séparateurs `/` ; `exclude`
retire à nouveau des sources. Sous Windows, les deux ignorent la casse (l’option `case_insensitive` le règle). Seules
les lignes qui contiennent du code comptent : les commentaires et les lignes faites de délimiteurs de bloc ne comptent
pas. Une région entre les commentaires `-- coverage: off` et `-- coverage: on` est laissée de côté : servez-vous-en
pour du code qui s’exécute dans un autre état Lua, comme un thread de pool, que le crochet de lignes ne peut pas voir.
Le rapport est du LCOV simple, que lisent `genhtml` et la plupart des services de couverture. L’enregistrement ralentit
l’exécution : ne l’activez donc que pour une exécution de couverture.

## Arrêter un test qui reste bloqué

Un test qui attend quelque chose qui n’arrive jamais garderait la série en attente pour toujours. L’option `timeout` du
lanceur donne à chaque test un nombre de secondes sur l’horloge du réacteur, `set_up` et `tear_down` compris : un test
qui dépasse échoue avec le message `the test exceeded the timeout of 30 s`, et les autres s’exécutent quand même. La
limite ne peut interrompre un test que lorsqu’il se suspend (une attente, une lecture, l’attente d’un futur) : un test
qui boucle sans se suspendre ne peut pas être arrêté de l’intérieur du processus ; une exécution en ligne de commande
(`hecate.test.main`) lit donc aussi `HECATE_TEST_TIMEOUT`, et une tâche d’intégration continue garde sa propre limite de
temps.

L’option `leaks = true` vérifie ce qu’un test laisse derrière lui : en plus des coroutines que le lanceur contrôle
toujours, un test qui se termine avec plus de handles libuv ouverts qu’au départ (un minuteur, une socket, un processus
que personne n’a fermé) échoue avec `leaked 1 libuv handle(s)`. Un cas dont les tests démarrent eux-mêmes un réacteur,
ou exécutent un `test.Runner`, déclare `synchronous = true` : ses tests s’exécutent alors hors de tout réacteur, car un
réacteur ne peut pas démarrer dans un autre.

## Limites

- Un `pattern` est généré à partir du sous-ensemble que `hecate.schema` accepte, en ASCII seulement. Un schéma de chaîne
  qui a aussi un `format`, ou dont aucune chaîne du motif ne satisfait `min_length` et `max_length`, lève
  `ArgumentError`.
- Les entiers se réduisent vers zéro, un pas à la fois près d’une borne lointaine.
- Un message d’échec montre les valeurs qui ont été comparées, et un contre-exemple est affiché en entier : ne donnez
  pas de vrais secrets à un test.
- La couverture compte des lignes, pas des branches, et elle ne voit que le code qui s’exécute dans l’état Lua du
  test.

## Aller plus loin

- [Utiliser SQL](../handle-real-traffic/use-sql.md) : une transaction de base de données par test, annulée après lui
  (`sql.fixture.transactional`).
- [Commandes de tous les jours](create-and-run-a-project.md) : `hecate test --filter`, `--jobs` et le reste de la
  boucle quotidienne.
- [Valider l’entrée avec des schémas](../make-it-serious/validate-with-schemas.md) : quoi tester ensuite, les refus
  d’une API, avec les réponses `422` que produisent les schémas.
- [Répondre aux erreurs avec des détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md) :
  tester les erreurs de votre domaine, avec l’état et le type qu’un client lit.
- [Construire une application avec des modules fonctionnels](../make-it-serious/build-an-application.md) : les fakes de
  `test.boot` comptent davantage dès qu’une application a des services.
