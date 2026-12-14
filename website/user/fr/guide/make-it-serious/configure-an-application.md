---
description: Donnez à l’étagère une configuration qui change entre votre portable et un serveur - déclarez les clés avec des schémas, écrivez un fichier par environnement, remplacez une valeur par une variable d’environnement, gardez un mot de passe hors de tout journal, et voyez quelle couche a fourni chaque valeur.
order: 4
source_hash: d835c573e2308fe6
---

# Configurer une application

*Mon étagère doit se comporter différemment sur mon portable, dans les tests et sur un serveur, et elle aura besoin d’un mot de passe de base de données. Où vit cette configuration, et comment garder le mot de passe en sûreté ?*

Jusqu’ici, l’étagère n’a aucune configuration. Chaque nombre est dans le code : la longueur par défaut d’une liste, le nom de
l’étagère. Cela marche jusqu’au jour où le même code doit tourner à trois endroits. Sur votre portable, vous voulez des
erreurs détaillées. En production, vous n’en voulez aucune, et vous voulez le journal sous une forme qu’une machine peut
lire. Et le jour où l’étagère passe dans une base de données, son mot de passe ne doit pas être dans le dépôt.

Cette page donne à l’étagère une **configuration** : quelques clés à elle, un fichier par environnement, un moyen de
remplacer une valeur depuis l’extérieur du code, et un secret. Le code est le projet `examples/bookshelf-configured`, qui
prolonge `examples/bookshelf-validated` de [Valider les entrées avec des schémas](validate-with-schemas.md).

## 1. Ce qu’est une configuration

Une [configuration](../../reference/glossary.md#configuration) (*configuration*) est l’ensemble des valeurs avec lesquelles
un processus démarre : un arbre de clés comme `shelf.default_limit` ou `database.port`. Dans hecate, elle a trois
propriétés, et chacune écarte une classe de mauvaises surprises.

- Elle est **lue une fois, au démarrage.** Il n’y a aucun moyen de la changer dans un processus qui tourne. Un
  changement demande un redémarrage.
- Elle est **validée au démarrage.** Les clés sont déclarées avec des schémas, exactement comme les entrées d’une route.
  Une valeur manquante ou invalide arrête l’application avant qu’elle serve une requête, avec un message qui dit quelle
  clé est fausse, et non à la première requête qui se trouve en avoir besoin.
- Elle est **immuable.** Une fois chargée, une écriture lève une erreur, de sorte qu’aucun code ne peut changer une clé
  dans le dos d’un autre.

Les valeurs viennent de plusieurs endroits, appelés [couches de configuration](../../reference/glossary.md#configuration)
(*configuration layers*). Chaque couche peut définir une clé, et quand deux couches définissent la même clé, la dernière
l’emporte.

```mermaid
flowchart TD
    A["1. valeurs par défaut du schéma"] --> M["fusion<br/>la dernière couche l'emporte"]
    B["2. config/default.lua"] --> M
    C["3. le fichier de l'environnement"] --> M
    D["4. variables d'environnement"] --> M
    E["5. fichiers de secrets"] --> M
    M --> V{"valide pour<br/>le schéma ?"}
    V -->|"oui"| F["configuration immuable"]
    V -->|"non"| X["le démarrage échoue<br/>chaque problème est listé"]
```

Les trois premières couches sont dans le dépôt et sont relues avec le code. Les deux dernières appartiennent à la
machine qui exécute l’application : c’est de là que vient un mot de passe. Le reste de la page construit chaque couche
pour l’étagère.

> [!NOTE] Pour en savoir plus : l’application en douze facteurs
> Garder hors du code ce qui varie d’un déploiement à l’autre, et le lire depuis l’environnement, est le troisième
> facteur de [The Twelve-Factor App](https://12factor.net/config). Les couches ci-dessus sont cette idée, avec une étape
> de validation en plus. La [spécification](https://github.com/hecate-framework/hecate/blob/main/docs/architecture/configuration.md)
> liste les choix que le facteur laisse ouverts.

## 2. Déclarer les clés de l’étagère

Une clé doit être déclarée avant de pouvoir être définie. Voici le module de configuration de l’étagère, `src/bookshelf/settings.lua` :

<!-- example: examples/bookshelf-configured/src/bookshelf/settings.lua -->
```lua
-- The settings of the application: the keys it declares, and how it loads
-- them. The framework declares its own keys (`logging`, `errors`, `server`,
-- ...) next to these.
local schema = require("hecate.schema")
local hecate = require("hecate")

local settings = {}

--- The defaults of the `shelf` section, in one place: the schema below uses
--- them, and so does an application built without a configuration.
settings.shelf_defaults = { name = "Bookshelf", default_limit = 20 }

--- The keys of the application, each a schema. A key with a default is
--- optional; a key without one is required, and the boot fails if no layer
--- gives it.
settings.properties = {
  shelf = schema.object({
    name = schema.default(schema.string({ min_length = 1, max_length = 40 }), settings.shelf_defaults.name),
    default_limit = schema.default(schema.integer({ minimum = 1, maximum = 100 }), settings.shelf_defaults.default_limit),
  }),
  database = schema.object({
    host = schema.default(schema.string(), "localhost"),
    port = schema.default(schema.integer({ minimum = 1, maximum = 65535 }), 5432),
    password = schema.string({ min_length = 1 }),
  }),
}

--- The keys whose values must never reach a log or a message.
settings.secrets = { "database.password" }

--- The options of `settings.load`: those of `hecate.config.load` that a caller
--- changes, the keys of the application being already set.
---@class bookshelf.configured.LoadOptions
---@field environment? string  the environment, instead of HECATE_ENV
---@field directory? string  the directory of the files, default `config`
---@field secrets_directory? string  where the platform mounts secret files
---@field getenv? fun(name: string): string?  reads one variable
---@field read_file? fun(path: string): string?, string?, boolean?  reads a file

--- Loads the configuration of the process. `options` are those of
--- `hecate.config.load` (`environment`, `directory`, `getenv`, ...): they
--- override what this function sets, which is how tests choose their own.
---@param options? bookshelf.configured.LoadOptions
---@return hecate.config.Configuration
function settings.load(options)
  ---@type hecate.config.LoadOptions
  local merged = { properties = settings.properties, secrets = settings.secrets }
  for key, value in pairs(options or {}) do merged[key] = value end
  return hecate.load_configuration(merged)
end

return settings
```

Lisez-le depuis le haut.

- `settings.properties` déclare deux sections, chacune un `schema.object`. Les constructeurs sont ceux de
  [Valider les entrées avec des schémas](validate-with-schemas.md) : `string`, `integer`, leurs bornes, et `default`.
- Une clé avec `schema.default(inner, value)` est facultative : quand aucune couche ne la définit, elle prend la valeur.
  C’est la couche 1. `shelf.default_limit` est un entier de 1 à 100, 20 sauf indication contraire.
- Une clé **sans** valeur par défaut est obligatoire. `database.password` n’en a pas, exprès : aucune valeur vaut mieux
  qu’une mauvaise, et une application qui n’a pas de mot de passe ne doit pas démarrer.
- `settings.secrets` liste les clés dont les valeurs sont secrètes. La section 5 explique ce que cela change.
- `settings.load` appelle `hecate.load_configuration`, le chargeur du framework, qui enveloppe les secrets pour que chaque
  destination (*sink*) de journal les reconnaisse. Les options de l’appelant l’emportent : c’est ainsi que les tests
  ci-dessous choisissent leur propre environnement.

Remarquez les six noms que l’application ne peut pas utiliser pour ses propres sections : `logging`, `limits`, `errors`,
`requests`, `server` et `cors` sont les **clés du framework**, que toute configuration déclare. La section 7 les
énumère.

## 3. Un fichier par environnement

Les couches 2 et 3 sont des fichiers dans `config/`. Chaque fichier renvoie une table, et les tables sont fusionnées clé
par clé. Le premier fichier contient ce que tous les environnements partagent :

<!-- example: examples/bookshelf-configured/config/default.lua -->
```lua
-- Settings that every environment shares. Environment files and variables
-- override them; nothing secret belongs here.
return {
  shelf = {
    name = "Bookshelf",
    default_limit = 20,
  },
  database = {
    host = "localhost",
    port = 5432,
  },
}
```

Un **[environnement](../../reference/glossary.md#configuration)** (*environment*) est le nom d’un profil de déploiement :
`development` sur votre portable, `test` dans les tests, `production` sur le serveur. Il sélectionne le fichier
`config/<environment>.lua`, qui remplace les valeurs par défaut. Pour le développement :

<!-- example: examples/bookshelf-configured/config/development.lua -->
```lua
-- Configuration of the development environment
-- (`hecate serve --env development`): one process, details in the errors, a
-- verbose log, and a password that only works on this machine.
return {
  server = { workers = 1 },
  errors = { expose_details = true },
  logging = { severity = "debug" },
  database = { password = "development-only" },
}
```

Ce fichier utilise trois clés que l’étagère n’a pas déclarées : `server`, `errors` et `logging` sont des clés du
framework. `errors.expose_details` est l’interrupteur que
[Répondre aux erreurs avec des détails de problème](map-domain-errors-to-problem-details.md) vous disait de n’activer
qu’en développement. Remarquez le mot de passe : une valeur qui marche sur un seul portable et nulle part ailleurs peut
être versionnée. Le fichier de test suit la même idée, avec son propre mot de passe (`test-only`) et sans clé
`logging`.

Pour la production, le fichier ne contient que ce qui diffère des valeurs par défaut et qu’on peut publier sans risque :

<!-- example: examples/bookshelf-configured/config/production.lua -->
```lua
-- Configuration of the production environment. It holds what differs from
-- the defaults and is safe to commit: the log goes to a collector as JSON
-- lines. The database password is not here: it comes from the environment
-- variable HECATE_DATABASE__PASSWORD or from a secret file.
return {
  logging = { sinks = { "json_lines" } },
  database = { host = "db.internal" },
}
```

Il n’y a pas de mot de passe. La clé est obligatoire : un processus de production à qui la machine n’en donne pas
refusera de démarrer. C’est l’échec voulu.

Comment l’application connaît-elle son environnement ? Elle lit la variable `HECATE_ENV`. La commande
`hecate serve --env development` la définit pour le processus qu’elle lance. Quand rien ne la définit, l’environnement
est **`production`** : un processus à qui l’on ne dit rien d’autre ne tourne jamais avec la configuration de développement.
Le nom est un mot en minuscules (lettres, chiffres et `_`, commençant par une lettre), il ne peut donc pas pointer hors
de `config/`.

Trois règles sur les fichiers, chacune évitant un piège :

- Un fichier est évalué dans un environnement vide : il n’a ni `require`, ni `os`, ni `io`. Il décrit des données, et ne
  peut pas calculer un mot de passe à partir de la machine. Il s’exécute aussi sous une limite sur le travail qu’il peut
  faire, que seul un fichier qui boucle par erreur atteint : voir [Un fichier lourd à dessein](#un-fichier-lourd-à-dessein).
- Les tables fusionnent clé par clé, mais **un tableau est remplacé, jamais fusionné**. Si `default.lua` liste trois
  origines autorisées et `production.lua` en liste une, la production en a une. Fusionner des listes est une source de
  surprises que personne ne peut relire.
- Une couche ne peut pas supprimer une clé. Pour désactiver quelque chose, déclarez une clé qui le dit.

`default.lua` peut manquer. `config/<environment>.lua` ne peut manquer que lorsque l’environnement n’a pas été nommé :
`--env prodction` (une faute de frappe) est une erreur, pas un repli silencieux sur les valeurs par défaut.

## 4. Remplacer une valeur depuis l’extérieur : les variables d’environnement

La couche 4 est l’environnement du processus. Elle permet à la machine de changer une valeur sans toucher à un fichier,
ce qui est la manière dont une plateforme (un conteneur, un gestionnaire de services) configure un programme.

Chaque clé a une **[variable d’environnement](../../reference/glossary.md#configuration)** (*environment variable*) dont
le nom est dérivé de son chemin : le préfixe `HECATE`, puis le chemin en majuscules, avec **deux tirets bas** entre les
segments.

- `shelf.default_limit` est `HECATE_SHELF__DEFAULT_LIMIT` ;
- `database.password` est `HECATE_DATABASE__PASSWORD` ;
- `server.grace_timeout` est `HECATE_SERVER__GRACE_TIMEOUT`.

Les deux tirets bas distinguent `max_depth` (une seule clé, un tiret bas à l’intérieur) d’une section `max` avec une clé
`depth`. Le texte de la variable est converti avec la **coercition** du schéma de la clé, comme une chaîne de requête :
`"5"` est un entier, `"true"` un booléen, `"a,b"` un tableau (découpé aux virgules). Un texte qui ne se convertit pas est
une erreur qui nomme la variable.

Seules les variables que le schéma dérive sont lues. Un `HECATE_DATABSE__PORT` égaré (une faute de frappe) est ignoré,
parce que l’environnement d’un processus est partagé avec d’autres programmes et que le framework ne peut pas distinguer
votre faute de frappe de la variable de quelqu’un d’autre. Les fautes de frappe dans les **fichiers** sont attrapées,
comme le montre la section 6.

## 5. Garder le mot de passe hors de tout journal

La clé `database.password` est listée dans `settings.secrets`. Une fois la configuration validée, le framework remplace
la valeur de chaque clé listée par un **[objet secret](../../reference/glossary.md#configuration)** (*secret object*).
L’afficher, le formater, le journaliser ou le mettre dans un message d’erreur donne `[redacted]`. Seul un appel à
`reveal()` donne la valeur, de sorte que chaque fuite doit être écrite exprès.

Un secret peut venir de n’importe quelle couche, mais un fichier du dépôt est le mauvais endroit pour un vrai. Deux
sources sont faites pour cela :

- la **variable d’environnement** `HECATE_DATABASE__PASSWORD`. Simple, mais un processus enfant hérite de
  l’environnement, et sous Linux `/proc/<pid>/environ` la montre à quiconque peut lire ce fichier ;
- un **[fichier de secret](../../reference/glossary.md#configuration)** (*secret file*) : un fichier qui contient la
  valeur d’une clé secrète, comme Docker et Kubernetes montent leurs secrets. La variable
  `HECATE_DATABASE__PASSWORD_FILE` nomme le fichier, ou l’option `secrets_directory` nomme le répertoire où la plateforme
  les monte, et le fichier est nommé comme la variable. Un fichier de secret l’emporte sur la variable d’environnement.
  Une fin de ligne finale est retirée de son contenu.

Préférez les fichiers. Appelez `reveal()` au dernier moment, là où la valeur sert (le pilote, la fonction de signature),
et ne stockez jamais la valeur révélée dans un champ d’un enregistrement ou d’une erreur.

## 6. Voir d’où vient chaque valeur

Le script `tour/layers.lua` du projet charge la configuration de production et demande, pour chaque clé, quelle couche
l’a emporté. Il s’exécute avec un environnement écrit dans le script, pour que sa sortie soit la même sur toutes les
machines. Lancez-le depuis le répertoire du projet avec `hecate run tour/layers.lua`.

<!-- example: examples/bookshelf-configured/tour/layers.lua -->
```lua
-- Where each setting of the bookshelf comes from, layer by layer. Run it from
-- the project directory: `hecate run tour/layers.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local settings = require("bookshelf.settings")

-- The project directory, so that the tour runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

--- Reads a file of the project: `config/production.lua` and the others.
local function read_file(path)
  local file, message = io.open(root .. "/" .. path, "rb")
  if not file then return nil, message, true end
  local text = file:read("a")
  file:close()
  return text
end

-- The environment of this run, written here so that the output does not
-- depend on your machine. A real process reads the real one.
local variables = {
  HECATE_ENV = "production",
  HECATE_DATABASE__PASSWORD = "s3cr3t",
  HECATE_SHELF__DEFAULT_LIMIT = "5",
}
local configuration = settings.load({
  getenv = function(name) return variables[name] end,
  read_file = read_file,
})
print(configuration:environment())
-- Prints: production

-- `get` reads a value by its dotted path, `source` says which layer won.
for _, path in ipairs({ "shelf.name", "shelf.default_limit", "database.host", "database.port", "errors.expose_details" }) do
  print(path, configuration:get(path), configuration:source(path))
  -- Prints: shelf.name	Bookshelf	config/default.lua
  -- shelf.default_limit	5	environment variable HECATE_SHELF__DEFAULT_LIMIT
  -- database.host	db.internal	config/production.lua
  -- database.port	5432	config/default.lua
  -- errors.expose_details	false	schema default
end

-- The password is a secret: printing it shows nothing, `reveal` gives it.
local password = configuration:get("database.password")
print(password, configuration:source("database.password"))
-- Prints: [redacted]	environment variable HECATE_DATABASE__PASSWORD
print(password:reveal())
-- Prints: s3cr3t

-- `describe` is the text to log at boot: one line per key, secrets hidden,
-- each with its source in parentheses (cut here to fit the page).
for line in configuration:describe():gmatch("[^\n]+") do
  if line:find("^database") then print((line:gsub(" %(.*$", ""))) end
  -- Prints: database.host = "db.internal"
  -- database.password = [redacted]
  -- database.port = 5432
end

-- The name of the variable of a key is derived from its path.
print(config.variable_name("HECATE", { "database", "password" }))
-- Prints: HECATE_DATABASE__PASSWORD

-- A secret file, as a container platform mounts it, wins over the variable.
local mounted = settings.load({
  getenv = function(name)
    return ({
      HECATE_ENV = "production",
      HECATE_DATABASE__PASSWORD = "from-the-environment",
    })[name]
  end,
  secrets_directory = "/run/secrets",
  read_file = function(path)
    if path == "/run/secrets/HECATE_DATABASE__PASSWORD" then return "from-a-file\n" end
    return read_file(path)
  end,
})
print(mounted:get("database.password"):reveal(), mounted:source("database.password"))
-- Prints: from-a-file	secret file /run/secrets/HECATE_DATABASE__PASSWORD

-- Without a password in any layer, the boot fails, and says where to set it.
local ok, failure = pcall(settings.load --[[@as function]], {
  getenv = function(name) return name == "HECATE_ENV" and "production" or nil end,
  read_file = read_file,
})
print(ok, failure.context.violations[1].path, failure.context.violations[1].code)
-- Prints: false	database.password	required

-- Every problem is reported at once, not only the first: a text that is not
-- a port, a key nobody declared, a missing secret.
local files = {
  ["config/default.lua"] = "return { shelf = {}, database = {} }",
  ["config/production.lua"] = "return { databse = { host = 'x' } }",
}
local _, bad = pcall(settings.load --[[@as function]], {
  getenv = function(name)
    return ({ HECATE_ENV = "production", HECATE_DATABASE__PORT = "eighty" })[name]
  end,
  read_file = function(path)
    if files[path] then return files[path] end
    return nil, "no such file", true
  end,
})
for _, violation in ipairs(bad.context.violations) do
  print(violation.path, violation.code, violation.source)
  -- Prints: database.password	required	-
  -- database.port	coercion	environment variable HECATE_DATABASE__PORT
  -- databse	additional_properties	config/production.lua
end
```

(Le script remplace deux fonctions, `getenv` et `read_file`, par les siennes. Ce sont des options du chargeur prévues
exactement pour cela : les tests et l’intégration. Par défaut, le chargeur lit le vrai environnement et les vrais
fichiers.)

Lisez la sortie dans l’ordre. L’environnement est `production`, pris dans la variable. Puis une ligne par clé, avec la
couche gagnante : le nom vient de `config/default.lua`, l’hôte de `config/production.lua`, la limite de 5 de la variable
(la couche la plus forte ici), et `errors.expose_details` de la valeur par défaut de son schéma, `false`, parce que ni
fichier ni variable n’y a touché. C’est la valeur sûre, et personne ne l’a écrite.

Puis le mot de passe. L’afficher donne `[redacted]`, `source` dit qu’il vient de la variable, et `reveal()` donne la
valeur. Le texte de `describe()` est ce qu’une application journalise au démarrage pour consigner avec quoi elle tourne :
une ligne par clé, chacune avec sa source, et le mot de passe caché.

Les trois derniers affichages sont des échecs, ce pour quoi existe la validation. Une clé sans valeur dans aucune couche
est une violation `required`. Et quand plusieurs choses sont fausses, une seule erreur les liste **toutes** : le mot de
passe, le port qui vaut `eighty`, et la clé `databse` qu’un fichier déclare par erreur. Chaque entrée a le `path` en notation
pointée, un `code` stable, et la `source` qui a fourni la valeur fautive (`-` quand aucune couche ne l’a fait). Le texte
de l’erreur est un rapport tout prêt qui termine chaque clé manquante par la manière d’en sortir, par exemple :

```text
config.load: invalid configuration (1 problem, environment production)
  database.password: the property is required [required] (-); set it in config/default.lua or config/production.lua, or with the environment variable HECATE_DATABASE__PASSWORD (or name a secret file in HECATE_DATABASE__PASSWORD_FILE)
```

Une erreur ne cite jamais une valeur : même un mauvais secret n’est donc pas divulgué par le message qui s’en plaint.

## 7. Laisser l’application utiliser sa configuration

Charger la configuration ne fait rien à soi seul. Vous la passez à l’application, dans `main.lua` :

<!-- example: examples/bookshelf-configured/main.lua -->
```lua
-- Starts the application: `hecate serve`, or `lua main.lua` from this
-- directory (port from PORT, default 8080). The environment comes from
-- `hecate serve --env <name>` or the variable HECATE_ENV; without either it
-- is `production`, which needs the database password from its own source.
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

local configuration = settings.load()
local port = tonumber(os.getenv("PORT") or "") or 8080
local app = bookshelf.application({ configuration = configuration, server = { host = "127.0.0.1", port = port } })
reactor.run(function() app:serve() end)
```

Deux choses se produisent avec `configuration = configuration`. D’abord, l’application y lit ses propres clés :
l’étagère donne `shelf.name` et `shelf.default_limit` à ses routes. Ensuite, les **clés du framework** activent le
comportement propre du framework, sans une ligne de code :

- `errors.expose_details` (`false`) ajoute la cause à un `500` générique et les messages à un `422` : pour le
  développement et les tests seulement. S’il vaut `true` en `production`, l’application journalise l’avertissement
  `expose_details_in_production` au démarrage.
- `requests.inputs` (`strict`) refuse une requête qui porte un paramètre que la route n’a pas déclaré. `lax` l’ignore.
- `logging.severity` (`informational`), `logging.severities`, `logging.sinks` (`console`), `logging.file.path`,
  `logging.async` (`false`) et `logging.redact` construisent le journaliseur.
  [Journaliser des enregistrements structurés](log-structured-records.md) explique chacun.
- `limits.max_depth` (1000) borne l’imbrication qu’acceptent `hecate.json` et `hecate.schema`. Un projet peut l’abaisser,
  jamais la relever.
- `server.workers` (`auto`), `server.strategy` (`auto`) et `server.grace_timeout` (30 secondes) façonnent la manière dont
  le processus sert et s’arrête. Gardez `grace_timeout` plus court que le délai d’arrêt de la plateforme.
- `cors.*` configure le filtre CORS, désactivé par défaut.

La validation des réponses suit aussi l’environnement : en `development` et `test`, l’application vérifie chaque réponse
avec son schéma, en `production` elle ne le fait pas. Une option explicite de `Application` l’emporte sur sa clé.

Le script `tour/behaviour.lua` montre l’effet sur l’étagère. Il démarre deux fois le même code, avec deux clés
changées par des variables.

<!-- example: examples/bookshelf-configured/tour/behaviour.lua -->
```lua
-- The same application, configured two ways. Run it from the project
-- directory: `hecate run tour/behaviour.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

-- The project directory, so that the tour runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

-- Logging is the subject of the next page: keep the records of this tour
-- in memory.
local quiet = log.Logger({ sinks = { log.MemorySink() } })
log.set_default(quiet)

--- Boots the application on the `test` environment, with some variables of
--- the environment replaced, and a client on it.
local function boot(variables)
  variables.HECATE_ENV = "test"
  local configuration = settings.load({
    directory = root .. "/config",
    getenv = function(name) return variables[name] end,
  })
  local options = bookshelf.options({ configuration = configuration, logger = quiet })
  return test.boot(options)
end

--- Adds two books, then asks for the list without a `limit`.
local function list_two(client)
  client:post("/authors", { json = { name = "Frank Herbert" } })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  client:post("/books", {
    json = { title = "Dune Messiah", isbn = "9780441172696", author_id = 1 },
  })
  return client:get("/books"):read_json()
end

reactor.run(function()
  -- The defaults: the name of the shelf and a `limit` of 20.
  local client = boot({})
  print(json.encode(client:get("/health"):read_json(), { canonical = true }))
  -- Prints: {"shelf":"Bookshelf","status":"ok"}
  print(#list_two(client))
  -- Prints: 2

  -- The same code, with two settings changed by variables of the
  -- environment: nothing in the source changed.
  local other = boot({
    HECATE_SHELF__NAME = "Town library",
    HECATE_SHELF__DEFAULT_LIMIT = "1",
  })
  print(json.encode(other:get("/health"):read_json(), { canonical = true }))
  -- Prints: {"shelf":"Town library","status":"ok"}
  print(#list_two(other))
  -- Prints: 1

  -- The client can still ask for more: `limit` is only a default.
  print(#other:get("/books?limit=2"):read_json())
  -- Prints: 2
end)
```

Remarquez que la vérification de santé nomme l’étagère d’après la configuration, et que deux livres sont ajoutés à
chaque fois mais que la seconde application en liste un : sa `limit` par défaut est 1. Un client qui demande `?limit=2`
obtient quand même les deux, parce que la clé n’est qu’une valeur par défaut. Le module de routes `books.lua` du
projet prend le nombre en argument pour construire le filtre de la liste ;
[Construire une application avec des modules fonctionnels](build-an-application.md) montre la manière plus propre, une
section de la configuration donnée à un contrôleur comme un service.

> [!NOTE] Pour en savoir plus : les tests
> Les tests du projet chargent l’environnement `test` de la même façon, avec `getenv` remplacé, et vérifient qu’une
> limite invalide fait échouer le chargement et qu’un fichier de secret donne le mot de passe.
> [Tester une application](../start/test-an-application.md) montre `test.boot`, qu’utilisent les deux scripts
> ci-dessus.

## Ce que vous avez maintenant

L’étagère a une configuration à elle, déclarés avec des schémas, avec un fichier par environnement. La machine peut remplacer
n’importe quelle valeur par une variable et fournir le mot de passe par une variable ou un fichier de secret. Une valeur
fausse ou manquante arrête le démarrage avec un rapport de chaque problème. Et vous pouvez demander à n’importe quelle
valeur d’où elle vient.

## Pour aller plus loin

- [Journaliser des enregistrements structurés](log-structured-records.md) : la page suivante. Les clés `logging.*`
  construisent un journaliseur, et cette page les a laissées à l’état de noms. Elle montre ce que contient un
  enregistrement, comment marquer les enregistrements d’une requête et comment cacher les secrets.
- [Construire une application avec des modules fonctionnels](build-an-application.md) : où doit vivre une clé quand
  l’application a beaucoup de fonctionnalités, et comment un contrôleur en reçoit un.
- [Avant la mise en production](before-going-to-production.md) : les clés qui ne doivent pas être celles de
  l’environnement de développement, sous forme de liste de vérifications, avec un script qui contrôle la configuration de
  production.
- [Répondre aux erreurs avec des détails de problème](map-domain-errors-to-problem-details.md) : ce que
  `errors.expose_details` change dans une réponse, et pourquoi il reste désactivé en production.
- [Clés de configuration](../../reference/configuration-keys.md) : chaque clé du framework, son type et sa valeur par
  défaut.
- [Exécuter avec Docker Compose](../ship-it/run-with-docker-compose.md) : les fichiers de secrets et les variables tels
  qu’une plateforme de conteneurs les fournit.

## Pour approfondir

### Les valeurs d’une configuration

`configuration:get(path)` renvoie une valeur typée par son chemin pointé, et valide le chemin : un chemin que le schéma
ne déclare pas lève une `ArgumentError`, si bien qu’une faute de frappe dans une clé n’est pas un `nil` silencieux. Une
section est renvoyée comme une `Section` figée, et un tableau comme une `List` figée. `configuration:values()` renvoie
la section racine, à lire champ par champ. `configuration:environment()` renvoie l’environnement,
`configuration:secrets()` les chemins pointés des secrets, triés, et `configuration:schema()` le JSON Schema 2020-12 de
chaque clé déclarée, que lisent les outils de documentation. Une clé secrète y porte `writeOnly = true`, et garde sa
valeur par défaut : un outil qui la documente ne doit pas afficher la valeur par défaut.

### Une section dont chaque clé a une valeur par défaut reste obligatoire

`shelf = schema.object({ ... })` avec une valeur par défaut sur chaque clé est elle-même obligatoire : si aucune couche
ne mentionne `shelf`, le chargement signale `shelf` comme manquante. L’étagère évite la question en nommant la section
dans `config/default.lua`.

### Deux chargeurs

`hecate.load_configuration` (aussi `kernel.load_configuration`) est `config.load` avec `hecate.log.Secret` comme
enveloppe et le lecteur d’environnement du réacteur. Préférez-le dans une application. `config.load` seul n’enveloppe
avec `hecate.log.Secret` que si `hecate.log` est déjà chargé, et sinon avec une classe à lui qui affiche toujours
`[redacted]` mais qu’une destination de journal ne reconnaît pas comme un secret. Sous Windows, le lecteur du réacteur
renvoie les valeurs non ASCII en UTF-8 quelle que soit la page de codes.

### Collisions, préfixes et fichiers de secrets en détail

Deux clés dont les noms de variable dérivés entrent en collision sont une erreur au chargement, de même qu’une clé
nommée comme `<PREFIX>_ENV` et un secret dont le `<NAME>_FILE` entre en collision avec une autre clé. Le préfixe est
l’option `env_prefix` (majuscules, chiffres et `_`). Une variable définie mais vide **est définie** : c’est la chaîne
vide pour une clé chaîne, et une erreur de coercition pour tout autre type. Les membres d’une table associative et les
éléments d’un tableau ne peuvent pas être nommés par une variable, si bien qu’une table associative ou un tableau
d’objets ne se configure que par des fichiers. Le chemin d’un fichier de secret nommé par `<NAME>_FILE` qui ne peut pas
être lu est une erreur, jamais ignorée, alors qu’un fichier manquant dans `secrets_directory` signifie simplement
l’absence de secret. Un fichier de secret est lu en entier, sans limite de taille ni vérification de ses permissions : le
chemin relève de l’opérateur.

### Un fichier lourd à dessein

Un fichier de configuration s’exécute sous une limite, pour qu’une erreur comme `while true do end` arrête le démarrage
au lieu de le bloquer. La limite porte sur les **instructions** que le fichier exécute (1 000 000 par défaut) et sur la
**croissance de la mémoire** pendant son exécution (16 Mio par défaut). Un fichier de quelques centaines de lignes
demande quelques milliers d’instructions : un fichier normal n’atteint jamais la limite. Un fichier qui l’atteint est
arrêté, et le démarrage échoue en indiquant la limite en vigueur et le moyen de la changer :

```text
config.load: config/production.lua: raised an error: instruction limit (instructions = 1000000; if this file is heavy on purpose, raise it with the option `evaluation_limits` of `config.load`)
```

Si le fichier est vraiment lourd, par exemple un long tableau qu’il construit avec une boucle, relevez la limite là où
l’application charge sa configuration, dans l’appel à `hecate.load_configuration` (ou à `config.load`) :

```lua
local configuration = hecate.load_configuration({
  properties = settings.properties,
  evaluation_limits = { instructions = 20000000, kilobytes = 64 * 1024 },
})
```

Les deux clés sont facultatives, et chacune prend un entier positif. Une clé omise garde sa valeur par défaut. Une valeur
qui n’est pas un entier positif, ou une clé qui n’est pas l’une des deux, est refusée à l’appel de la fonction.

Deux choses à retenir. Le chiffre de la mémoire est la croissance de tout le tas de Lua pendant l’exécution du fichier,
déchets non encore collectés compris : un fichier proche de la limite peut passer à un démarrage et échouer à un autre,
gardez une large marge. Et la limite protège contre les erreurs, pas contre un fichier hostile : un seul appel en C qui
alloue beaucoup, comme `("x"):rep(1e10)`, ne peut pas être interrompu.
