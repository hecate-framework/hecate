---
description: Une liste de contrôle avant de déployer une application hecate - environnement, journalisation et masquage, secrets, détails d’erreur, journal d’accès, écoute et limites, workers et arrêt.
hecate: "0.x"
lua: "5.5"
order: 15
source_revision: a44423990706420b3704be1bc728283d68bfe69b
---

# Avant la mise en production

Ce guide est une liste de contrôle à parcourir avant de déployer une application construite avec `hecate.kernel`. Il
est écrit pour hecate 0.x et Lua 5.5.

Chaque point nomme la clé ou l’option qui le commande, et son défaut. La plupart des défauts sont déjà le choix sûr. La
liste vous dit lesquels, et ceux que vous devez définir vous-même.

Une *clé* est lue dans la [configuration](../reference/glossary.md), l’arbre clé-valeur validé avec lequel
le processus démarre. Les clés viennent de fichiers, de variables d’environnement et de fichiers de secrets, et
`Application({ configuration = configuration })` les applique. Une option explicite d’`Application` l’emporte sur sa
clé.

Certains réglages sont des *options* uniquement, sans clé ni variable d’environnement : les points le disent. La façon
dont les couches, les fichiers et les variables d’environnement se combinent est décrite dans
[Configurer une application](configure-an-application.md).

## L’environnement

L’[environnement](../reference/glossary.md) (*environment*) est le nom du profil de déploiement. Il
sélectionne `config/<environnement>.lua`.

- [ ] **L’environnement est `production`.** C’est l’option `environment` de `config.load`, sinon `HECATE_ENV`, sinon
  `production`. Un processus à qui l’on ne dit rien s’exécute en production.

  Vérifiez qu’aucun script de déploiement, aucune image ni aucun fichier `.env` ne définit `HECATE_ENV=development` ou
  `HECATE_ENV=test`. Pour échouer rapidement, vérifiez `configuration:environment() == "production"` dans votre point
  d’entrée.
- [ ] **`config/production.lua` laisse les réglages de développement dehors.** Les valeurs de développement et de test
  appartiennent uniquement à `config/development.lua` et `config/test.lua` :

  - `errors.expose_details = true` ;
  - `requests.inputs = "lax"` ;
  - un `server.grace_timeout` bas.

  Ne les mettez jamais dans `config/default.lua`, que tous les environnements lisent.
- [ ] **La validation des réponses est désactivée, ou activée par choix.** L’option `validate_responses` (sans clé) vaut
  `true` par défaut en `development` et `test`, et `false` ailleurs. Activez-la en production seulement si vous
  acceptez son coût sur chaque réponse.

## Détails d’erreur

- [ ] **`errors.expose_details` vaut `false`** (le défaut ; `HECATE_ERRORS__EXPOSE_DETAILS`). Lorsqu’elle vaut `true` :

  - une entrée 422 porte le message de chaque [violation](../reference/glossary.md#types-and-validation) ;
  - une 500 porte le membre d’extension `debug`.

  `debug` contient la classe de l’erreur, son message et, lorsque l’objet d’erreur en porte une, sa trace d’appels.
  Pour une erreur Lua ordinaire, le message nomme le fichier source et la ligne. `debug.message` contient le message de
  l’erreur et celui de chacune de ses causes : le texte d’une erreur de pilote enveloppée atteint donc aussi le client.
- [ ] **Ne vous fiez pas au seul avertissement de démarrage.** L’application journalise un `warning` de code
  `expose_details_in_production` au démarrage lorsque la clé vaut `true`. Elle ne le fait que lorsqu’une `configuration`
  est donnée et que son environnement est exactement `production`.

  Un environnement nommé `staging` ne donne aucun avertissement. Pas davantage `expose_details = true` passé comme
  option sans configuration. Faites échouer le déploiement si l’enregistrement apparaît.
- [ ] **`requests.inputs` vaut `strict`** (le défaut ; `HECATE_REQUESTS__INPUTS`). Une requête qui porte un paramètre de
  requête non déclaré est alors refusée avec une 422. La réponse nomme chacun de ces paramètres, jamais sa valeur : un
  client apprend donc tout de suite qu’il a mal orthographié un paramètre.

## Journalisation

- [ ] **Chargez la configuration avec `kernel.load_configuration`**, et non `config.load` directement. Il passe
  `hecate.log.Secret` comme option `wrap_secret` : tout puits de journalisation affiche alors une clé secrète comme
  `[redacted]`.

  `config.load` seul fait la même chose uniquement lorsque `hecate.log` est déjà chargé. Sinon il utilise sa propre
  classe. Cette classe affiche encore `[redacted]` avec `tostring`, mais un puits ne la reconnaît pas comme un secret.
- [ ] **Laissez la configuration construire le journaliseur.** Une option explicite `logger` d’`Application` remplace le
  journaliseur construit à partir des clés `logging.*`. Aucune ne s’applique alors, `logging.redact` comprise : donnez à
  un tel journaliseur sa propre liste `redact`.
- [ ] **Choisissez la gravité.** Une [gravité](../reference/glossary.md#logging) (*severity*) est l’urgence d’un
  enregistrement. `logging.severity` vaut `informational` par défaut (`HECATE_LOGGING__SEVERITY`).

  Les noms sont les huit gravités de la RFC 5424, de `emergency` à `debug` ; `info` n’existe pas. `debug` en production
  enregistre beaucoup plus que nécessaire. `logging.severities` donne à un journaliseur une gravité propre, appariée
  exactement à son nom.
- [ ] **Choisissez les puits.** `logging.sinks` vaut `{ "console" }` par défaut : des lignes lisibles sur la sortie
  standard.

  - Utilisez `json_lines` lorsqu’une plateforme collecte les journaux : un objet JSON par ligne, toujours sur la sortie
    standard.
  - `file` exige `logging.file.path`.
  - Définissez `logging.async = true` pour envelopper chaque puits dans un `AsyncSink` lorsqu’un puits est lent, afin
    qu’il ne retarde pas une requête.
- [ ] **Sachez ce que `logging.async` perd.** Chaque `AsyncSink` met en file au plus 1024 enregistrements. Au-delà, il
  les abandonne silencieusement. Le puits les compte, mais le journaliseur construit à partir de la configuration ne
  donne pas accès à ce compteur.
- [ ] **Prenez en charge les permissions et la rétention du fichier de journal.** Le puits `file` crée son fichier avec
  les permissions que laisse l’umask du processus, et ne fait jamais de rotation. Définissez vous-même l’umask, les
  permissions du répertoire et la rétention.

### Ce que le framework enregistre

- [ ] **Sachez ce que le framework enregistre.** À `informational` et au-dessus, il enregistre :

  - l’adresse d’écoute (`informational`), les workers démarrés et rechargés (`notice`), et les signaux reçus
    (`notice`) ;
  - une erreur non gérée d’une action (`error`, « unhandled error while serving a request ») ;
  - une erreur causée par le client (`warning`, « request refused »), avec les mêmes champs qu’une erreur non gérée ;
  - une action qui échoue d’une façon que le noyau ne traite pas lui-même, comme une échéance expirée (`error`,
    « http.Server: the action failed »), avec la méthode, le chemin sans la requête, et l’erreur ;
  - une [poignée de main](../reference/glossary.md#concurrency) TLS échouée (`warning`), avec l’adresse du
    [pair](../reference/glossary.md#concurrency) (*peer*), l’autre extrémité de la connexion. Derrière un proxy, c’est
    l’adresse du proxy ;
  - les échecs d’acceptation, et les connexions qu’un worker n’a pas pu prendre (`warning`).

  L’enregistrement d’une erreur non gérée contient la méthode, le chemin **sans** la requête, la classe de l’erreur, son
  code, son message et la trace d’appels.

  - Tant que `errors.expose_details` est faux, le champ `traceback` nomme chaque cause de l’erreur par sa classe et son
    code seulement (`caused by: hecate.postgresql.QueryError (23505)`), jamais par son message.
  - Avec la clé vraie (développement et test), il porte aussi le message de chaque cause. Une erreur de pilote
    enveloppée amène alors son texte dans les journaux.
  - Avec la clé vraie, une erreur qui porte des violations (un `check` échoué) journalise aussi le JSON Pointer de la
    première dans le champ `pointer`. Ce pointeur peut contenir une clé envoyée par le client ; aucun message ne la
    nomme jamais.

  Certaines réponses ne sont **pas** journalisées :

  - une entrée que le noyau refuse (422, 400 pour un contenu qui n’est pas du JSON, 415), qui est renvoyée et non
    levée ;
  - un problème de statut inférieur à 500 qu’une action renvoie ou lève ;
  - les requêtes que le serveur refuse avant l’exécution de toute action (400, 408, 413, 414, 417, 431, 501).

  Seul un journal d’accès les voit.

  L’adresse du pair est une donnée personnelle dans certaines juridictions : décidez combien de temps les
  enregistrements sont conservés.
- [ ] **Gardez les données personnelles hors des chemins.** Le `path` journalisé retire la requête, mais pas les
  paramètres de chemin. Une route telle que `/users/{email}` écrit l’adresse électronique dans chaque enregistrement
  d’une requête échouée.
- [ ] **Ne journalisez jamais en entier l’argument de `on_error`.** L’option `on_error` de `server` reçoit l’objet
  d’erreur lui-même, avec son contexte et ses causes. Une chaîne de connexion ou un message de pilote peut s’y trouver.
  Enregistrez plutôt sa classe et son code.

## Secrets

- [ ] **Chaque clé secrète est listée dans `secrets`.** Passez les chemins pointés des feuilles à
  `kernel.load_configuration`, par exemple `secrets = { "database.password", "session.signing_key" }`.

  Une clé listée est enveloppée après validation dans un [objet secret](../reference/glossary.md)
  (*secret object*) : `tostring` donne `[redacted]`, et seul `reveal()` donne la valeur. Un chemin inconnu est une
  `ArgumentError` au chargement : une faute de frappe ne peut donc pas laisser une clé sans protection.

  Une clé qui n’est pas listée est une chaîne ordinaire. Elle est affichée en entier par `describe()`, dans les
  journaux, et dans tout message que l’application construit avec elle. Les erreurs de validation de `config.load` ne
  citent jamais une valeur, listée ou non.

  Une fois toutes les clés secrètes listées, `configuration:describe()` peut être journalisé sans risque au démarrage.
- [ ] **Les secrets viennent de fichiers de secrets**, sinon de variables d’environnement, jamais d’un fichier du dépôt.
  Un [fichier de secret](../reference/glossary.md) (*secret file*) contient la valeur d’une seule clé
  secrète. Une clé secrète est lue dans :

  - le fichier nommé par `<NOM>_FILE`, par exemple `HECATE_DATABASE__PASSWORD_FILE` ;
  - ou `<secrets_directory>/<NOM>`, lorsque l’option `secrets_directory` est définie, comme un secret Docker ou
    Kubernetes est monté.

  Un fichier de secret l’emporte sur la variable d’environnement. Préférez les fichiers : les processus enfants héritent
  de l’environnement, et sous Linux `/proc/<pid>/environ` le montre.
- [ ] **Appelez `reveal()` au dernier moment**, là où la valeur est utilisée (le pilote, la fonction de signature). Ne
  stockez jamais la valeur révélée dans un champ d’un enregistrement ou d’une erreur.

## Le masquage ne lit pas le texte libre

Le journaliseur masque par **nom de champ**, jamais en analysant du texte. C’est le point le plus facile à rater.

- [ ] **`logging.redact` liste les noms de vos propres champs sensibles** (`HECATE_LOGGING__REDACT`, séparés par des
  virgules). Les noms sont ajoutés à `log.DEFAULT_REDACT`, la liste intégrée, qui n’est jamais remplacée. Cette liste
  contient `password`, `secret`, `token`, `api_key`, `authorization`, `cookie`, `session` et d’autres.

  Les noms sont appariés exactement, sans tenir compte de la casse : `user_pin` ne correspond pas à `pin`.
- [ ] **Les noms ne sont appariés que dans des tables simples.** Un champ imbriqué dans une table simple est masqué à
  toute profondeur, jusqu’à 16 niveaux : `{ headers = { authorization = token } }` est sûr.

  Un objet avec une métatable, comme `request.fields`, n’est pas inspecté, et le puits `json_lines` l’écrit tel quel.
  Copiez plutôt les champs dont vous avez besoin dans une table simple.
- [ ] **Aucun secret n’est jamais écrit dans un message ou un message d’erreur.**
  `logger:error("login failed for " .. password)` enregistre le mot de passe. Tout comme
  `error("cannot connect with " .. dsn)` : le message d’une erreur non gérée est un champ de l’enregistrement, et le
  client le reçoit aussi lorsque `errors.expose_details` vaut `true`.

  Mettez les valeurs dans des champs nommés, ou mieux, omettez-les : `logger:warning("login failed", { user = id })`.

## Le journal d’accès

Le framework n’écrit aucun journal d’accès. Si vous en voulez un, passez un crochet `on_response` dans l’option
`server` d’`Application`. Il reçoit, une fois par réponse :

- la méthode et la `target` ;
- le statut ;
- les octets envoyés et la durée ;
- `failed` : la réponse n’a pas été envoyée complètement ;
- `refused` : le serveur a répondu avant l’exécution de toute action.

Les points ci-dessous s’appliquent à ce crochet.

- [ ] **Retirez la requête de `target` avant de l’enregistrer.** `target` est la cible de la requête telle que reçue,
  requête comprise. Une chaîne de requête peut porter un jeton (`?access_token=...`), une adresse électronique ou un
  code de réinitialisation.

  Enregistrez la partie avant `?`, comme le font les enregistrements du framework. Ou n’enregistrez que les paramètres
  de requête que vous savez inoffensifs.
- [ ] **N’enregistrez ni les en-têtes ni le contenu de la requête.** La liste de masquage apparie des noms de champs :
  `Authorization` et `Cookie` ne sont donc cachés que sous ces noms, dans une table simple.
- [ ] **Gardez le crochet léger**, ou confiez l’enregistrement à un `AsyncSink` : il s’exécute à chaque réponse. Une
  erreur levée par le crochet est écartée, testez-le donc.

## Écoute et limites

- [ ] **Le serveur écoute là où vous le voulez.** `host`, une option de `server` sans clé de configuration, vaut
  `127.0.0.1` par défaut : cette machine seulement.

  Dans un conteneur, définissez `server = { host = "0.0.0.0" }` (ou `"::"`), faute de quoi un port publié ne répond à
  rien. L’hôte doit être une adresse numérique. Un nom est refusé, car il se lierait à toutes les adresses qu’il
  résout.
- [ ] **Bornez le nombre de connexions.** `max_connections`, une option de `server` sans clé de configuration, n’a pas
  de limite par défaut. Fixez-en une sous la limite de descripteurs du processus (`ulimit -n`), en laissant de la place
  pour la base de données et les connexions sortantes.
- [ ] **Bornez la durée d’une action.** Le serveur n’a pas de délai sur l’action. Enveloppez le travail lent dans
  `reactor.deadline`, dans l’action ou dans un filtre, pour qu’une dépendance bloquée ne retienne pas une connexion
  indéfiniment.

  Attrapez la `DeadlineExceededError` et répondez vous-même 503 ou 504. Non attrapée, elle donne une 500 générique et un
  enregistrement de journal sans trace d’appels.
- [ ] **Vérifiez les limites de contenu et de durée.** Deux bornes s’appliquent à chaque requête :

  - le contenu d’une requête est limité à 1 MiB (`max_content`, une 413 au-delà) ;
  - le contenu d’une requête doit arriver dans les 300 secondes suivant sa [tête](../reference/glossary.md#http)
    (*head*), sa ligne de départ et ses champs (`request_timeout`, une 408 au-delà).

  Elles s’appliquent à tout le serveur. Ne les augmentez que si une route comme un téléversement l’exige, et acceptez
  que chaque route reçoive la borne la plus haute. Chaque borne et son défaut figurent dans le guide « Définir les
  limites, les délais et TLS du serveur HTTP » (`http-limits-timeouts-and-tls`, pas encore traduit).
- [ ] **Abaissez la profondeur d’imbrication si vos documents sont peu profonds.** `limits.max_depth` (1000 par défaut,
  le plafond ; `HECATE_LIMITS__MAX_DEPTH`) borne ensemble l’imbrication acceptée par `hecate.json` et `hecate.schema`.
  Une valeur plus basse rend moins coûteux le refus d’un document hostile très imbriqué.
- [ ] **Avec TLS, bornez les poignées de main.** `max_handshakes`, `handshake_timeout` et `max_handshake_bytes` limitent
  ce qu’un client silencieux ou lent peut retenir avant sa première requête. Voir la section TLS du guide des limites.

## Workers et arrêt

- [ ] **Choisissez le nombre de workers.** `server.workers` vaut `"auto"` par défaut : un worker par cœur moins un, au
  moins 1 (`HECATE_SERVER__WORKERS` ; `1` signifie un seul processus qui sert seul, comme dans les configurations de
  développement et de test générées ; `hecate serve --workers N` le fixe pour une exécution).

  Au-dessus de 1, le [primaire](../reference/glossary.md#concurrency) (*primary*), le processus qui démarre et
  supervise les workers, démarre autant de [workers](../reference/glossary.md#concurrency). Il répartit les connexions
  avec `server.strategy`, la [stratégie d’écoute](../reference/glossary.md#concurrency) (*listening strategy*) (`auto`
  vaut `round_robin` tant que `reuseport` n’est pas pris en charge). Voir
  [Service multiprocessus](../explanation/multi-process-serving.md).
- [ ] **Les signaux atteignent le processus.** Exécutez l’application comme premier processus du conteneur, ou derrière
  un init qui transmet les signaux.

  - `SIGTERM` et `SIGINT` lancent un arrêt en douceur ; un second arrête immédiatement.
  - Avec plusieurs workers, `SIGHUP` les remplace un par un par des workers exécutant le code neuf. Avec un seul
    processus, il est ignoré.
  - Windows ne délivre pas `SIGTERM` : là, seul Ctrl+C arrête en douceur.
- [ ] **Gardez la gestion des signaux activée.** Avec `signals = false`, l’application ne surveille pas les signaux. Un
  processus ordinaire se termine alors sur `SIGTERM` sans purger. Le premier processus d’un conteneur Linux l’ignore :
  rien ne se passe alors jusqu’à ce que la plateforme le tue à l’expiration de son délai.
- [ ] **`server.grace_timeout` est plus court que le délai d’arrêt de la plateforme.** C’est la
  [période de grâce](../reference/glossary.md#http) (*grace period*), qui vaut 30 secondes par défaut
  (`HECATE_SERVER__GRACE_TIMEOUT`). Sur `SIGTERM` ou `SIGINT`, les requêtes en cours disposent de ce temps pour se
  terminer, puis elles sont annulées.

  `docker stop` attend 10 secondes avant de tuer le processus, Kubernetes 30 secondes par défaut. Avec les défauts des
  deux, la plateforme tue le processus avant que hecate ait fini. Fixez la clé quelques secondes sous le délai de la
  plateforme, ou augmentez celui de la plateforme.

## Étapes suivantes

- [Configurer une application](configure-an-application.md) : les couches, les variables d’environnement et les
  fichiers de secrets en détail.
- [Journaliser des enregistrements structurés](log-structured-records.md) : puits, secrets et limites de volume.
- Définir les limites, les délais et TLS du serveur HTTP : chaque borne et son défaut (guide
  `http-limits-timeouts-and-tls`, pas encore traduit).
