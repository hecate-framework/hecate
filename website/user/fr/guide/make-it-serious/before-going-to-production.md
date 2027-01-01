---
description: Une liste de vérifications à parcourir avant que de vrais utilisateurs atteignent l’étagère - l’environnement, les détails d’erreur, la journalisation et le masquage, les secrets, le journal d’accès, l’écoute et les limites, les workers et l’arrêt, la base de données, les fichiers et les requêtes sortantes - avec un script qui contrôle la configuration de production, et les pages de Livrer qui prolongent chaque point.
order: 8
source_hash: 160e1596b8f40119
---

# Avant la mise en production

*Mon étagère marche sur mon portable. Que dois-je vérifier avant de la mettre devant de vrais utilisateurs ?*

Une installation de développement est généreuse. Elle montre la cause d’une erreur, journalise tout, sert son propre
contrat, écoute avec un seul processus et fait confiance à ceux qui l’appellent. La production est l’inverse. Cette page
est une liste de vérifications : chaque point nomme la clé ou l’option qui le commande, sa valeur par défaut, et ce qui
tourne mal si vous l’ignorez. La plupart des valeurs par défaut sont déjà le choix sûr, et la liste dit lesquelles le
sont et lesquelles vous devez fixer vous-même. Elle clôt cette partie du guide : vous avez une étagère validée,
configurée, structurée, et voici le dernier regard avant qu’elle quitte votre machine.

```mermaid
flowchart TD
    E["L'environnement<br/>production, pas development"] --> D["Détails d'erreur<br/>rien ne fuit vers les clients"]
    D --> L["Journalisation<br/>les bons enregistrements, pas de secrets"]
    L --> S["Secrets<br/>enveloppés, hors du dépôt"]
    S --> A["Le journal d'accès<br/>et la chaîne de requête"]
    A --> N["Écoute et limites<br/>qui peut se connecter, combien"]
    N --> W["Workers et arrêt<br/>plusieurs processus, un arrêt propre"]
    W --> B["Base de données, fichiers, requêtes sortantes<br/>TLS, secrets, bornes"]
    B --> G["Livrer<br/>la partie suivante du guide"]
```

Deux mots d’abord. Une **clé** est lue dans la [configuration](../../reference/glossary.md#configuration), l’arbre validé
avec lequel le processus démarre (fichiers, variables d’environnement, fichiers de secrets), et
`Application({ configuration = configuration })` l’applique. Une **option** explicite de `Application` l’emporte sur sa
clé. Certains points sont des options seulement, sans clé ni variable d’environnement : ils le disent.
Comment les couches se combinent est expliqué dans [Configurer une application](configure-an-application.md).

## Exécuter les vérifications comme un script

Beaucoup de points de cette liste sont des valeurs que vous pouvez lire dans la configuration. Un script qui les lit
vaut mieux qu’un humain qui s’en souvient, et vous pouvez l’exécuter en CI contre la configuration de production.
L’étagère en a un, `tour/preflight.lua`. Lancez-le avec `hecate run tour/preflight.lua`.

<!-- example: examples/bookshelf-structured/tour/preflight.lua -->
```lua
-- The checks of "Before going to production", as a script that you can run
-- in CI against the production configuration. Run it from the project
-- directory: `hecate run tour/preflight.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

-- The project directory, so that the script runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

-- The environment of the deployment, as the platform sets it: the password
-- comes from outside the repository.
local variables = { HECATE_ENV = "production", HECATE_DATABASE__PASSWORD = "s3cr3t" }
local configuration = settings.load({
  directory = root .. "/config",
  getenv = function(name) return variables[name] end,
})

--- One line of the report: ok or FAIL, then what was checked.
---@param passed boolean
---@param what string
---@return string
local function report(passed, what)
  return (passed and "ok    " or "FAIL  ") .. what
end

print(report(configuration:environment() == "production", "the environment is production"))
-- Prints: ok    the environment is production
print(report(configuration:get("errors.expose_details") == false, "error details are off"))
-- Prints: ok    error details are off
print(report(configuration:get("requests.inputs") == "strict", "undeclared parameters are refused"))
-- Prints: ok    undeclared parameters are refused
print(report(configuration:get("logging.severity") ~= "debug", "the severity is not debug"))
-- Prints: ok    the severity is not debug
local sinks = configuration:get("logging.sinks")
print(report(sinks[1] == "json_lines", "the log is written as JSON lines"))
-- Prints: ok    the log is written as JSON lines
print(report(tostring(configuration:get("database.password")) == "[redacted]", "the password is wrapped"))
-- Prints: ok    the password is wrapped
print(report(not configuration:describe():find("s3cr3t", 1, true), "describe() hides the password"))
-- Prints: ok    describe() hides the password

-- The contract is not served by default in production.
reactor.run(function()
  local quiet = log.Logger({ sinks = { log.MemorySink() } })
  log.set_default(quiet)
  local client = test.boot(bookshelf.options({
    configuration = configuration,
    logger = quiet,
    openapi = { info = { title = "bookshelf", version = "0.1.0" } },
  }))
  print(report(client:get("/openapi.json").status == 404, "the contract is not served"))
  -- Prints: ok    the contract is not served
end)
```

Chaque ligne dit `ok` ou `FAIL`. Ici tous les contrôles passent, parce que `config/production.lua` et les valeurs par
défaut sont les valeurs sûres, et parce que le script donne le mot de passe comme le ferait une plateforme, par
l’environnement. Changez `production.lua` pour mettre `expose_details = true`, ou oubliez la variable, et le rapport
nomme ce qui est cassé. Ajoutez vos propres lignes à mesure que l’application grandit. Le reste de la page est le
raisonnement derrière chaque ligne, et les points qu’aucun script ne peut lire.

## 1. L’environnement

L’[environnement](../../reference/glossary.md#configuration) est le nom du profil de déploiement. Il sélectionne
`config/<environment>.lua`.

- [ ] **L’environnement est `production`.** C’est l’option `environment` de `config.load`, sinon `HECATE_ENV`, sinon
  `production`. Un processus à qui l’on ne dit rien tourne en production.

  Vérifiez qu’aucun script de déploiement, aucune image ni aucun fichier `.env` ne définit `HECATE_ENV=development` ou
  `HECATE_ENV=test`. Pour échouer vite, vérifiez `configuration:environment() == "production"` dans votre point
  d’entrée.
- [ ] **`config/production.lua` garde la configuration de développement dehors.** Les valeurs de développement et de test
  appartiennent à `config/development.lua` et `config/test.lua` seulement :

  - `errors.expose_details = true` ;
  - `requests.inputs = "lax"` ;
  - un `server.grace_timeout` bas.

  Ne les mettez jamais dans `config/default.lua`, que tous les environnements lisent.
- [ ] **La validation des réponses est désactivée, ou activée par choix.** L’option `validate_responses` (sans clé) vaut
  `true` par défaut en `development` et `test`, et `false` ailleurs. Ne l’activez en production que si vous acceptez son
  coût sur chaque réponse.
- [ ] **Le contrat est servi exprès.** L’option `openapi` ne sert `GET /openapi.json` par défaut que dans l’environnement
  `development`. En production, laissez-la désactivée sauf si vos clients en ont besoin là. Voir
  [Servir et exporter le contrat](serve-and-export-the-contract.md).

## 2. Détails d’erreur

- [ ] **`errors.expose_details` vaut `false`** (la valeur par défaut ; `HECATE_ERRORS__EXPOSE_DETAILS`). Quand il vaut
  `true` :

  - une entrée de 422 porte le message de chaque [violation](../../reference/glossary.md#types-and-validation) ;
  - un 500 porte le membre d’extension `debug`.

  `debug` contient la classe de l’erreur, son message et, quand l’objet d’erreur en contient une, sa trace d’appels. Pour
  une erreur Lua simple, le message nomme le fichier source et la ligne. `debug.message` contient le message de l’erreur
  et de chacune de ses causes, si bien que le texte d’une erreur de pilote enveloppée atteint aussi le client.
- [ ] **Ne vous fiez pas seulement à l’avertissement du démarrage.** L’application journalise un `warning` avec le code
  `expose_details_in_production` au démarrage quand la clé vaut `true`. Elle ne le fait que lorsqu’une `configuration`
  est donnée et que son environnement est exactement `production`.

  Un environnement nommé `staging` ne donne aucun avertissement. Pas plus que `expose_details = true` passé comme option
  sans configuration. Faites échouer le déploiement si l’enregistrement apparaît.
- [ ] **`requests.inputs` vaut `strict`** (la valeur par défaut ; `HECATE_REQUESTS__INPUTS`). Une requête qui porte un
  paramètre de requête non déclaré est alors refusée avec un 422. La réponse nomme chaque paramètre de ce genre, jamais
  sa valeur, si bien qu’un client apprend tout de suite l’existence d’un paramètre mal orthographié.

## 3. Journalisation

[Journaliser des enregistrements structurés](log-structured-records.md) explique chaque mécanisme. Voici les points à
vérifier.

- [ ] **Chargez la configuration avec `kernel.load_configuration`** (aussi `hecate.load_configuration`), pas `config.load`
  directement. Elle passe `hecate.log.Secret` comme option `wrap_secret`, si bien que chaque destination de journal
  affiche une clé secrète comme `[redacted]`.

  `config.load` seul n’en fait autant que lorsque `hecate.log` est déjà chargé. Sinon il utilise sa propre classe.
  Cette classe affiche toujours `[redacted]` par `tostring`, mais une destination ne la reconnaît pas comme un secret.
- [ ] **Laissez la configuration construire le journaliseur.** Une option `logger` explicite de `Application` remplace le
  journaliseur construit à partir des clés `logging.*`. Aucune ne s’applique alors, `logging.redact` comprise : donnez à
  un tel journaliseur sa propre liste `redact`.
- [ ] **Choisissez la gravité.** `logging.severity` vaut `informational` par défaut (`HECATE_LOGGING__SEVERITY`).

  Les noms sont les huit gravités de la RFC 5424, de `emergency` à `debug` ; il n’y a pas de `info`. `debug` en
  production enregistre bien plus que nécessaire. `logging.severities` donne à un journaliseur une gravité à lui,
  comparée exactement à son nom.
- [ ] **Choisissez les destinations.** `logging.sinks` vaut `{ "console" }` par défaut : des lignes lisibles par un humain
  sur la sortie standard.

  - Utilisez `json_lines` quand une plateforme collecte les journaux : un objet JSON par ligne, toujours sur la sortie
    standard.
  - `file` demande `logging.file.path`.
  - Définissez `logging.async = true` pour envelopper chaque destination dans une `AsyncSink` quand une destination est
    lente, afin qu'elle ne retienne pas une requête.
- [ ] **Sachez ce que perd `logging.async`.** Chaque `AsyncSink` met en file au plus 1024 enregistrements. Au-delà, elle
  les écarte en silence. La destination les compte, mais le journaliseur construit à partir de la configuration ne donne
  pas accès à ce compte.
- [ ] **Prenez en charge les permissions et la rétention du fichier de journal.** La destination `file` crée son fichier
  avec les permissions que laisse le umask du processus, et ne fait jamais de rotation. Fixez vous-même le umask, les
  permissions du répertoire et la rétention.

### Ce que le framework enregistre

- [ ] **Sachez ce que le framework enregistre.** À `informational` et au-dessus, il enregistre :

  - l’adresse d’écoute (`informational`), les workers démarrés et rechargés (`notice`), et les signaux reçus
    (`notice`) ;
  - une erreur non gérée d’une action (`error`, « unhandled error while serving a request ») ;
  - une erreur que le client a provoquée (`warning`, « request refused »), avec les mêmes champs qu’une erreur non
    gérée ;
  - une action qui échoue d’une façon que le noyau ne traite pas lui-même, comme une échéance expirée (`error`,
    « http.Server: the action failed »), avec la méthode, le chemin sans la requête, et l'erreur ;
  - une poignée de main TLS échouée (`warning`), avec l’adresse du [pair](../../reference/glossary.md#concurrency), le
    bout distant de la connexion. Derrière un proxy, c'est l'adresse du proxy ;
  - les échecs d’acceptation, et les connexions qu’un worker n’a pas pu prendre (`warning`).

  L’enregistrement d’une erreur non gérée contient la méthode, le chemin **sans** la requête, la classe de l’erreur, son
  code, son message et la trace d’appels.

  - Tant que `errors.expose_details` est faux, le champ `traceback` nomme chaque cause de l’erreur par sa classe et son
    code seulement (`caused by: IntegrityViolationError (hecate.sql.IntegrityViolationError)`), jamais par son message.
  - Avec la clé vraie (développement et test), il porte aussi le message de chaque cause. Une erreur de pilote enveloppée
    amène alors son texte dans les journaux.
  - Avec la clé vraie, une erreur qui porte des violations (un `check` échoué) journalise aussi le JSON Pointer de la
    première dans le champ `pointer`. Ce pointeur peut contenir une clé que le client a envoyée ; aucun message ne la
    nomme.

  Certaines réponses ne sont **pas** journalisées :

  - une entrée que le noyau refuse (422, 400 pour un contenu qui n’est pas du JSON, 415), qui est renvoyée, pas levée ;
  - un problème de statut inférieur à 500 qu’une action renvoie ou lève ;
  - les requêtes que le serveur refuse avant qu’une action s’exécute (400, 408, 413, 414, 417, 431, 501).

  Seul un journal d’accès les voit.

  L’adresse du pair est une donnée personnelle dans certaines juridictions : décidez combien de temps les enregistrements
  sont conservés.
- [ ] **Gardez les données personnelles hors des chemins.** Le `path` journalisé retire la requête, mais pas les
  paramètres de chemin. Une route comme `/users/{email}` écrit l’adresse e-mail dans chaque enregistrement d’une requête
  échouée.
- [ ] **Ne journalisez jamais en entier l’argument de `on_error`.** L’option `on_error` de `server` reçoit l’objet
  d’erreur lui-même, avec son contexte et ses causes. Une chaîne de connexion ou un message de pilote peut s’y trouver.
  Enregistrez plutôt sa classe et son code.

## 4. Secrets

- [ ] **Chaque clé secrète est listée dans `secrets`.** Passez les chemins pointés des feuilles à
  `kernel.load_configuration`, par exemple `secrets = { "database.password", "session.signing_key" }`. L’étagère le fait
  dans `settings.secrets`.

  Une clé listée est enveloppée après validation dans un [objet secret](../../reference/glossary.md#configuration) :
  `tostring` donne `[redacted]`, et seul `reveal()` donne la valeur. Un chemin inconnu est une `ArgumentError` au
  chargement, si bien qu’une faute de frappe ne peut pas laisser une clé non protégée.

  Une clé qui n’est pas listée est une chaîne ordinaire. Elle est affichée en entier par `describe()`, dans les
  journaux, et dans tout message que l’application construit avec elle. Les erreurs de validation de `config.load` ne
  citent jamais une valeur, listée ou non.

  Une fois que chaque clé secrète est listée, `configuration:describe()` peut être journalisé sans risque au démarrage.
- [ ] **Les secrets viennent de fichiers de secrets**, ou sinon de variables d’environnement, jamais d’un fichier du
  dépôt. Un [fichier de secret](../../reference/glossary.md#configuration) contient la valeur d’une clé secrète. Une clé
  secrète est lue depuis :

  - le fichier nommé par `<NAME>_FILE`, par exemple `HECATE_DATABASE__PASSWORD_FILE` ;
  - ou `<secrets_directory>/<NAME>`, quand l’option `secrets_directory` est définie, comme un secret Docker ou
    Kubernetes est monté.

  Un fichier de secret l’emporte sur la variable d’environnement. Préférez les fichiers : les processus enfants héritent
  de l’environnement, et sous Linux `/proc/<pid>/environ` le montre.
- [ ] **Appelez `reveal()` au dernier moment**, là où la valeur sert (le pilote, la fonction de signature). Ne stockez
  jamais la valeur révélée dans un champ d’un enregistrement ou d’une erreur.

## 5. Le masquage ne lit pas le texte libre

Le journaliseur masque par **nom de champ**, jamais en analysant du texte. C’est le point le plus facile à rater.

- [ ] **`logging.redact` liste les noms de vos propres champs sensibles** (`HECATE_LOGGING__REDACT`, séparés par des
  virgules). Les noms sont ajoutés à `log.DEFAULT_REDACT`, la liste intégrée, qui n’est jamais remplacée. Cette liste
  contient `password`, `secret`, `token`, `api_key`, `authorization`, `cookie`, `session` et d’autres.

  Les noms sont comparés exactement, sans tenir compte de la casse : `user_pin` ne correspond pas à `pin`.
- [ ] **Les noms ne sont comparés que dans les tables simples.** Un champ imbriqué dans une table simple est masqué à
  toute profondeur, jusqu’à 16 niveaux : `{ headers = { authorization = token } }` est sûr.

  Un objet à métatable, comme `request.fields`, n’est pas inspecté, et la destination `json_lines` l’écrit tel quel.
  Copiez plutôt les champs dont vous avez besoin dans une table simple.
- [ ] **Aucun secret n’est jamais écrit dans un message ou un message d’erreur.**
  `logger:error("login failed for " .. password)` enregistre le mot de passe. Tout comme
  `error("cannot connect with " .. dsn)` : le message d’une erreur non gérée est un champ de l’enregistrement, et le
  client le reçoit aussi quand `errors.expose_details` vaut `true`.

  Mettez les valeurs dans des champs nommés, ou mieux, laissez-les de côté :
  `logger:warning("login failed", { user = id })`.

## 6. Le journal d’accès

Le framework n’écrit aucun journal d’accès de lui-même. Si vous en voulez un, passez un crochet `on_response` dans
l’option `server` d’`Application`. Il reçoit, une fois par réponse :

- la méthode et la `target` ;
- le statut ;
- les octets envoyés et la durée ;
- `failed` : la réponse n’a pas été envoyée complètement ;
- `refused` : le serveur a répondu avant qu’une action s’exécute.

Les points ci-dessous s’appliquent à ce crochet.

- [ ] **Retirez la requête de `target` avant de l’enregistrer.** `target` est la cible de requête telle que reçue, chaîne
  de requête comprise. Une chaîne de requête peut porter un jeton (`?access_token=...`), une adresse e-mail ou un code de
  réinitialisation.

  Enregistrez la partie avant `?`, comme le font les enregistrements du framework. Ou n’enregistrez que les paramètres de
  requête dont vous savez qu’ils sont inoffensifs.
- [ ] **N’enregistrez ni les en-têtes ni le contenu des requêtes.** La liste de masquage compare des noms de champs, si
  bien que `Authorization` et `Cookie` ne sont cachés que sous ces noms, dans une table simple.
- [ ] **Gardez le crochet léger**, ou confiez l’enregistrement à une `AsyncSink` : il s’exécute à chaque réponse. Une
  erreur levée par le crochet est écartée, testez-le donc.

## 7. Écoute et limites

- [ ] **Le serveur écoute là où vous le voulez.** `host`, une option de `server` sans clé de configuration, vaut
  `127.0.0.1` par défaut : cette machine seulement.

  Dans un conteneur, définissez `server = { host = "0.0.0.0" }` (ou `"::"`), faute de quoi un port publié ne répond
  rien. L’hôte doit être une adresse numérique. Un nom est refusé, parce qu’il lierait toutes les adresses qu’il résout.
- [ ] **Bornez le nombre de connexions.** `max_connections`, une option de `server` sans clé de configuration, n’a pas de
  limite par défaut. Fixez-en une sous la limite de descripteurs du processus (`ulimit -n`), en laissant de la place pour
  la base de données et les connexions sortantes.
- [ ] **Bornez la durée d’une action.** Le serveur n’a pas de délai sur l’action. Enveloppez le travail lent dans
  `reactor.deadline`, dans l’action ou dans un filtre, pour qu’une dépendance bloquée ne retienne pas une connexion
  éternellement.

  Attrapez la `DeadlineExceededError` et répondez 503 ou 504 vous-même. Non attrapée, elle donne un 500 générique et un
  enregistrement sans trace d’appels.
  [Échéances et annulation](../concurrency-and-processes/deadlines-and-cancellation.md) montre comment.
- [ ] **Vérifiez les limites de contenu et de durée.** Deux bornes s’appliquent à chaque requête :

  - le contenu d’une requête est limité à 1 Mio (`max_content`, un 413 au-delà) ;
  - le contenu d’une requête doit arriver dans les 300 secondes qui suivent sa
    [tête](../../reference/glossary.md#http), sa ligne de départ et ses champs (`request_timeout`, un 408 au-delà).

  Elles s’appliquent à tout le serveur. Ne les relevez que si une route comme un envoi de fichier en a besoin, et
  acceptez que chaque route obtienne la borne plus haute. Chaque borne et sa valeur par défaut sont dans
  [Définir les limites, les délais et TLS du serveur HTTP](../ship-it/http-limits-timeouts-and-tls.md).
- [ ] **Abaissez la profondeur d’imbrication si vos documents sont peu profonds.** `limits.max_depth` (1000 par défaut,
  le plafond ; `HECATE_LIMITS__MAX_DEPTH`) borne l’imbrication acceptée conjointement par `hecate.json` et
  `hecate.schema`. Une valeur plus basse rend moins coûteux le refus d’un document hostile très imbriqué.
- [ ] **Listez les origines de navigateur autorisées à appeler l’API, et aucune autre.** CORS est désactivé tant que
  vous ne l’activez pas (`cors.enabled`, `HECATE_CORS__ENABLED`) et n’autorise aucune origine par défaut. Ne l’activez
  que lorsqu’une application de navigateur servie depuis une autre origine appelle l’API. Listez ses origines exactement
  comme le navigateur les écrit (`https://app.example.com`), et seulement les méthodes et les champs d’en-tête dont elle
  a besoin. Jamais `*` pour une API qui utilise des identifiants : le démarrage le refuse. Voir
  [Utiliser le filtre CORS fourni](../handle-real-traffic/filters.md#utiliser-le-filtre-cors-fourni).
- [ ] **Avec TLS, bornez les poignées de main.** `max_handshakes`, `handshake_timeout` et `max_handshake_bytes`
  limitent ce qu’un client silencieux ou lent peut retenir avant sa première requête. Voir la section TLS de
  [la page des limites](../ship-it/http-limits-timeouts-and-tls.md).

## 8. Workers et arrêt

- [ ] **Choisissez le nombre de workers.** `server.workers` vaut `"auto"` par défaut : un worker par cœur moins un, au
  moins 1 (`HECATE_SERVER__WORKERS` ; `1` veut dire un processus qui sert seul, comme dans les configurations de
  développement et de test générées ; `hecate serve --workers N` le fixe pour une exécution).

  Au-dessus de 1, le [primaire](../../reference/glossary.md#concurrency), le processus qui démarre et supervise les
  workers, démarre autant de [workers](../../reference/glossary.md#concurrency). Il répartit les connexions avec
  `server.strategy`, la [stratégie d’écoute](../../reference/glossary.md#concurrency) (`auto` est `round_robin` tant que
  `reuseport` n’est pas pris en charge). Voir [Déploiement multi-processus](../ship-it/multi-process-deployment.md).
- [ ] **L’état n’est pas gardé dans le processus.** Chaque worker est un processus séparé. L’étagère de cette partie garde
  ses livres en mémoire, donc avec plusieurs workers chacun a sa propre étagère et un livre ajouté par l’un est inconnu
  des autres. Exécutez un seul worker jusqu’à ce que l’état soit dans une base de données, ou n’importe où que tous les
  workers partagent.
- [ ] **Les signaux atteignent le processus.** Exécutez l’application comme premier processus du conteneur, ou derrière un
  init qui transmet les signaux.

  - `SIGTERM` et `SIGINT` démarrent un arrêt en douceur ; un second arrête immédiatement.
  - Avec plusieurs workers, `SIGHUP` les remplace un par un par des workers qui exécutent le nouveau code. Avec un seul
    processus, il est ignoré.
  - Windows ne délivre pas de `SIGTERM` : là, seul Ctrl+C arrête en douceur.
- [ ] **Gardez la gestion des signaux active.** Avec `signals = false`, l’application ne surveille pas les signaux. Un
  processus ordinaire se termine alors sur `SIGTERM` sans se vider. Le premier processus d’un conteneur Linux l’ignore,
  donc rien ne se passe tant que la plateforme ne le tue pas à son délai.
- [ ] **`server.grace_timeout` est plus court que le délai d’arrêt de la plateforme.** C’est la
  [période de grâce](../../reference/glossary.md#http), et elle vaut 30 secondes par défaut
  (`HECATE_SERVER__GRACE_TIMEOUT`). Sur `SIGTERM` ou `SIGINT`, les requêtes en cours ont ce temps pour finir, puis elles
  sont annulées.

  `docker stop` attend 10 secondes avant de tuer le processus, Kubernetes 30 secondes par défaut. Avec les valeurs par
  défaut des deux, la plateforme tue le processus avant que hecate ait fini. Fixez la clé quelques secondes sous le
  délai de la plateforme, ou relevez celui de la plateforme.

## 9. La base de données, les fichiers et les requêtes sortantes

Passez ce que votre application n’utilise pas. Les pages de [Gérer le trafic réel](../handle-real-traffic/index.md)
montrent chaque paquet ; voici les points à vérifier avant la production.

### Les connexions

- [ ] **L’URL de connexion est un secret.** Elle contient le mot de passe. Gardez-la dans une clé listée dans
  `secrets`, et n’appelez `reveal()` que là où le pool est créé. Un champ nommé `url` ou `database_url` **n’est pas**
  dans `log.DEFAULT_REDACT` : ne le journalisez jamais, ou ajoutez son nom à `logging.redact`. Un `sql.Pool` garde son
  URL dans un champ : ne journalisez donc jamais l’objet pool non plus.
- [ ] **Encodez le mot de passe dans l’URL.** `/`, `?`, `#`, `@` et `%` s’écrivent `%2F`, `%3F`, `%23`, `%40` et `%25`.
- [ ] **`hecate migrate` reçoit l’URL d’un fichier ou de l’environnement.** Utilisez `database_file` dans
  `hecate.project.lua` (gardez ce fichier hors du dépôt) ou `HECATE_DATABASE_URL`. Une option `--database` apparaît
  dans la liste des processus.
- [ ] **TLS est actif pour une base de données sur un autre hôte.**
  [PostgreSQL](../handle-real-traffic/use-postgresql.md) et [MySQL ou MariaDB](../handle-real-traffic/use-mysql.md)
  exigent un certificat vérifié pour tout hôte qui n’est pas local. Vérifiez qu’aucune URL ne porte `sslmode=disable`,
  `sslmode=prefer` ou `tls=false`. [Redis](../handle-real-traffic/use-redis.md) fait l’inverse : il se connecte **sans**
  TLS, sauf si vous écrivez `rediss://` ou fixez `tls`.
- [ ] **L’utilisateur de base de données de l’application n’a que les droits nécessaires.** Exécutez les migrations avec
  un autre utilisateur, autorisé à modifier le schéma de la base.

### Les bornes

- [ ] **Bornez la durée d’une instruction.** Les pilotes ne fixent aucun délai d’instruction. Entourez le travail de
  `reactor.deadline`, ou utilisez une limite du serveur (pour PostgreSQL, l’entrée `statement_timeout` de l’option de
  connexion `parameters`).
- [ ] **Dimensionnez les pools ensemble.** `max_size` (10 par défaut) vaut pour un pool, et chaque worker a ses propres
  pools. Le nombre de workers multiplié par `max_size` doit rester sous la limite de connexions du serveur.
  `acquire_timeout` (30 secondes par défaut) lève `PoolTimeoutError` quand aucune connexion n’est libre.
- [ ] **Bornez la taille d’un résultat.** `max_rows`, une option de connexion des trois pilotes SQL, n’a pas de borne
  par défaut. Paginez toute liste qu’un client peut demander.

### Ce qui arrive dans les journaux

- [ ] **N’écrivez jamais une valeur dans le texte d’une instruction.** Liez-la. À la sévérité `debug`, chaque
  instruction est journalisée (`sql.query`, son texte, jamais ses paramètres) : un littéral écrit dans le texte l’est
  donc avec lui. À partir d’une seconde, une instruction donne aussi `sql.slow_query` (`warning`), qui ne contient le
  texte qu’en `debug`. Les pilotes journalisent par `log.default()` : avec une option `logger` de `Application`, donnez
  aussi ce logger aux pilotes.
- [ ] **Un message d’erreur de base de données peut citer ce qui a été envoyé.** Il figure alors dans l’enregistrement
  d’une erreur non gérée. SQLite cite un chemin JSON ou une requête plein texte liés qu’il ne sait pas lire, PostgreSQL
  cite le nom d’un rôle ou d’un paramètre de configuration qui n’existe pas, et Redis cite les arguments d’une commande
  inconnue et le texte d’une erreur de script. Validez une telle valeur avant de l’envoyer, ou attrapez l’erreur.
- [ ] **Validez une valeur avant d’en construire une requête.** L’erreur d’une opération de requête qui refuse un
  argument, comme `limit`, peut citer cet argument.

### Les fichiers et les requêtes sortantes

- [ ] **Envoyez un fichier nommé par un client avec `http.file.response`**, depuis un répertoire où les utilisateurs non
  fiables ne peuvent pas écrire. Le fichier est lu en entier, jusqu’à `max_size` (16 Mio par défaut), et les noms cachés
  sont refusés sauf si `allow_hidden` est fixé. Envoyez un téléversement en pièce jointe.
- [ ] **Une URL choisie par un client reçoit `check_address`.** Sans elle, le client HTTP se connecte n’importe où, y
  compris sur votre propre réseau. Voir
  [Refuser les adresses internes](../handle-real-traffic/use-the-http-client.md#refuser-les-adresses-internes).

## Ce que vous avez maintenant

Vous avez une liste de ce qu’une installation de développement se permet et qu’une installation de production ne peut
pas, chaque point avec sa clé et sa valeur par défaut, et un script qui lit la configuration et dit quels points
échouent. Ce que la liste ne peut pas vérifier pour vous, c’est ce que vous écrivez : aucun secret dans un message,
aucune donnée personnelle dans un chemin, une échéance autour du travail lent.

## Pour aller plus loin

Vous quittez cette partie avec une application validée, configurée, structurée et documentée. La partie suivante,
[Livrer](../ship-it/index.md), la porte sur une machine. Chaque page prolonge certains des points ci-dessus.

- [Définir les limites, les délais et TLS du serveur HTTP](../ship-it/http-limits-timeouts-and-tls.md) : chaque borne de
  la section 7 avec sa valeur par défaut, et comment servir du HTTPS (ce qu’est un certificat, pourquoi un client lui
  fait confiance).
- [Livrer sur un serveur](../ship-it/deliver-to-a-server.md) : construire une archive de livraison, l’exécuter comme un
  service systemd, changer de version avec un lien symbolique et revenir en arrière, avec un proxy inverse devant pour
  TLS.
- [Exécuter avec Docker Compose](../ship-it/run-with-docker-compose.md) : les images, une installation de développement
  qui recharge au changement, et une installation de production verrouillée. C’est de là que viennent
  `host = "0.0.0.0"` et les fichiers de secrets.
- [Déploiement multi-processus](../ship-it/multi-process-deployment.md) : les workers et les signaux de la section 8 en
  profondeur, un arrêt en douceur, un rechargement progressif, et la vérification de santé d’une plateforme de
  conteneurs.

De retour dans cette partie :

- [Configurer une application](configure-an-application.md) : les couches derrière chaque clé nommée ici, et les fichiers
  de secrets.
- [Journaliser des enregistrements structurés](log-structured-records.md) : destinations, masquage par nom,
  identifiant de requête et limites de volume.
- [Répondre aux erreurs avec des détails de problème](map-domain-errors-to-problem-details.md) : ce qu’`expose_details`
  ajoute à une réponse.
- [Encaisser le trafic réel](../handle-real-traffic/index.md) : les questions qui viennent une fois que de vrais clients
  utilisent l’API.
